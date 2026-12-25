// Part of DynamicNotch, not of the upstream adapter. Compiled into the same framework.
#import <AppKit/AppKit.h>

#import "MediaRemoteAdapter.h"
#import "adapter/commands.h"
#import "adapter/globals.h"
#import "adapter/keys.h"
#import "adapter/now_playing.h"
#import "utility/helpers.h"

// macOS elects one "now playing" player and may keep a paused one elected while another
// app plays. This stream follows the player that is audible instead. It prints the same
// JSON lines as the upstream stream, plus "elected": commands only reach that player.

static NSDictionary *g_printed;
static int g_shownPID;
static NSUInteger g_generation;
static NSMutableDictionary<NSNumber *, NSNumber *> *g_startOrder;

/// Elected and playing, then the latest other player that plays, then the one already shown, then the elected one.
int active_player_choose(int elected, int shown, NSDictionary<NSNumber *, NSNumber *> *playing, NSDictionary<NSNumber *, NSNumber *> *order) {
    if ([playing[@(elected)] boolValue]) return elected;
    int best = 0;
    for (NSNumber *pid in playing) {
        if (![playing[pid] boolValue]) continue;
        if (best == 0 || [order[pid] integerValue] > [order[@(best)] integerValue]) best = pid.intValue;
    }
    if (best) return best;
    return playing[@(shown)] ? shown : elected;
}

static void print(NSDictionary *payload) {
    BOOL same = g_printed && [g_printed[kMRAProcessIdentifier] isEqual:payload[kMRAProcessIdentifier]] &&
                [g_printed[kMRATitle] isEqual:payload[kMRATitle]];
    NSMutableDictionary *changes = [NSMutableDictionary dictionary];
    if (same) {
        NSMutableSet *keys = [NSMutableSet setWithArray:payload.allKeys];
        [keys addObjectsFromArray:g_printed.allKeys];
        // Cover art is often dropped for a moment and delivered again.
        if (!payload[kMRAArtworkData]) [keys removeObject:kMRAArtworkData];
        for (NSString *key in keys) {
            if (![g_printed[key] isEqual:payload[key]]) changes[key] = payload[key] ?: NSNull.null;
        }
        if (changes.count == 0) return;
        if (!payload[kMRAArtworkData] && g_printed[kMRAArtworkData]) {
            NSMutableDictionary *kept = [payload mutableCopy];
            kept[kMRAArtworkData] = g_printed[kMRAArtworkData];
            payload = kept;
        }
    } else if (g_printed && g_printed.count == 0 && payload.count == 0) {
        return;
    }
    g_printed = [payload copy];
    NSString *line = serializeJsonDictionarySafe(@{@"type" : @"data", @"diff" : @(same), @"payload" : same ? changes : payload}, false);
    if (line) printOut(line);
}

static void show(id client, id path, int elected, BOOL isPlaying, NSUInteger generation) {
    MediaRemote *mr = g_mediaRemote;
    int pid = mr.nowPlayingClientGetProcessIdentifier(client);
    __block NSDictionary *info;
    __block NSArray *commands;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    mr.getNowPlayingInfoForPlayer(path, true, g_serialdispatchQueue, ^(NSDictionary *result, id artwork) {
        info = [result copy];
        dispatch_group_leave(group);
    });
    dispatch_group_enter(group);
    mr.getSupportedCommandsForPlayer(path, g_serialdispatchQueue, ^(NSArray *result) {
        commands = convertSupportedCommandsList(result);
        dispatch_group_leave(group);
    });
    dispatch_group_notify(group, g_serialdispatchQueue, ^{
        if (generation != g_generation) return;
        NSMutableDictionary *data = convertNowPlayingInformation(info ?: @{}, true, false, false) ?: [NSMutableDictionary dictionary];
        if ([data[kMRATitle] length] == 0) { print(@{}); return; }
        data[kMRAProcessIdentifier] = @(pid);
        data[kMRABundleIdentifier] = (__bridge NSString *)mr.nowPlayingClientGetBundleIdentifier(client);
        if ([client respondsToSelector:@selector(parentApplicationBundleIdentifier)]) {
            data[kMRAParentApplicationBundleIdentifier] = [client parentApplicationBundleIdentifier];
        }
        data[kMRAPlaying] = @(isPlaying);
        data[kMRASupportedCommands] = commands;
        data[@"elected"] = @(pid == elected);
        g_shownPID = pid;
        print(data);
    });
}

static void refresh(void) {
    NSUInteger generation = ++g_generation;
    MediaRemote *mr = g_mediaRemote;
    mr.getNowPlayingApplicationPID(g_serialdispatchQueue, ^(int elected) {
        mr.getNowPlayingClients(g_serialdispatchQueue, ^(NSArray *clients) {
            NSMutableDictionary *byPID = [NSMutableDictionary dictionary], *paths = [NSMutableDictionary dictionary], *playing = [NSMutableDictionary dictionary];
            dispatch_group_t group = dispatch_group_create();
            for (id client in clients) {
                NSNumber *pid = @(mr.nowPlayingClientGetProcessIdentifier(client));
                id path = (__bridge_transfer id)mr.nowPlayingPlayerPathCreate(mr.getLocalOrigin(), client, nil);
                if (pid.intValue <= 0 || !path) continue;
                byPID[pid] = client;
                paths[pid] = path;
                playing[pid] = @NO;
                dispatch_group_enter(group);
                mr.getPlaybackStateForPlayer(path, g_serialdispatchQueue, ^(unsigned int state) {
                    playing[pid] = @(state == 1);
                    dispatch_group_leave(group);
                });
            }
            dispatch_group_notify(group, g_serialdispatchQueue, ^{
                if (generation != g_generation) return;
                NSNumber *pid = @(active_player_choose(elected, g_shownPID, playing, g_startOrder));
                if (byPID[pid]) show(byPID[pid], paths[pid], elected, [playing[pid] boolValue], generation);
                else print(@{});
            });
        });
    });
}

/// Several notifications describe one change, so they are answered once.
static void scheduleRefresh(void) {
    static NSUInteger pending;
    NSUInteger ticket = ++pending;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), g_serialdispatchQueue, ^{
        if (ticket == pending) refresh();
    });
}

void active_player_stream(void) {
    MediaRemote *mr = g_mediaRemote;
    if (!mr.getNowPlayingClients || !mr.getPlaybackStateForPlayer || !mr.nowPlayingPlayerPathCreate || !mr.getNowPlayingInfoForPlayer ||
        !mr.getSupportedCommandsForPlayer || !mr.getLocalOrigin || !mr.nowPlayingClientGetProcessIdentifier || !mr.nowPlayingClientGetBundleIdentifier) {
        fail(@"Per-player information is not available on this system");
    }
    g_startOrder = [NSMutableDictionary dictionary];
    void (^changed)(NSNotification *) = ^(NSNotification *note) {
        int pid = [note.userInfo[kMRMediaRemoteNowPlayingApplicationPIDUserInfoKey] intValue];
        BOOL started = [note.name isEqualToString:@"kMRMediaRemotePlayerIsPlayingDidChangeNotification"] &&
                       [note.userInfo[kMRMediaRemoteNowPlayingApplicationIsPlayingUserInfoKey] boolValue];
        dispatch_async(g_serialdispatchQueue, ^{
            static NSInteger order;
            if (started && pid > 0) g_startOrder[@(pid)] = @(++order);
            scheduleRefresh();
        });
    };
    for (NSString *name in @[ @"kMRMediaRemotePlayerIsPlayingDidChangeNotification", @"kMRMediaRemotePlayerNowPlayingInfoDidChangeNotification",
                              kMRMediaRemoteNowPlayingInfoDidChangeNotification, kMRMediaRemoteNowPlayingApplicationDidChangeNotification,
                              kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification, kMRMediaRemoteSupportedCommandsDidChangeNotification ]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:changed];
    }
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidTerminateApplicationNotification object:nil queue:nil usingBlock:changed];
    mr.registerForNowPlayingNotifications(g_serialdispatchQueue);
    if (mr.setWantsSupportedCommandsChangedNotifications) mr.setWantsSupportedCommandsChangedNotifications(true);
    dispatch_async(g_serialdispatchQueue, ^{ refresh(); });
    CFRunLoopRun();
}
