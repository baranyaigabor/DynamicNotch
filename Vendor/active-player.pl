#!/usr/bin/perl
# Part of DynamicNotch. Loads the adapter framework and streams the audible player.
# Usage: active-player.pl /path/to/MediaRemoteAdapter.framework
use strict;
use warnings;
use DynaLoader;

my $framework = shift @ARGV or die "Missing framework path\n";
my $handle = DynaLoader::dl_load_file("$framework/MediaRemoteAdapter", 0) or die DynaLoader::dl_error() . "\n";
my $symbol = DynaLoader::dl_find_symbol($handle, "active_player_stream") or die "Symbol not found\n";
DynaLoader::dl_install_xsub("main::active_player_stream", $symbol);
active_player_stream();
