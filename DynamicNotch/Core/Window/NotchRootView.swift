import SwiftUI

struct NotchRootView: View {
    @Environment(AppServices.self) private var services
    let machine: NotchStateMachine

    var body: some View {
        let geometry = machine.geometry
        ZStack(alignment: .top) {
            if let detached = machine.state.detached {
                let width = geometry.bubbleWidth(for: detached)
                SplitBubbleView(activity: detached, size: geometry.bubbleSize)
                    .frame(height: machine.size.height)
                    .offset(x: machine.size.width / 2 + NotchGeometry.bubbleGap + width / 2)
                    .transition(.offset(x: -(NotchGeometry.bubbleGap + width)).combined(with: .scale(scale: 0.4)).combined(with: .opacity))
            }
            if let privacy = machine.privacy, !machine.state.isExpanded, machine.state != .siriAura {
                let bubble = machine.state.detached.map { NotchGeometry.bubbleGap + geometry.bubbleWidth(for: $0) } ?? 0
                PrivacyDot(kind: privacy.kind)
                    .frame(height: machine.size.height)
                    .offset(x: machine.size.width / 2 + bubble + NotchGeometry.bubbleGap + NotchGeometry.dotSize / 2)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
            surface
        }
        .padding(.top, geometry.topGap)
        // Everything at once: the surface, the bubble and the dot.
        .offset(y: machine.isAway ? -(geometry.topGap + geometry.barHeight + 12) : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var surface: some View {
        let geometry = machine.geometry, state = machine.state
        switch geometry.mode {
        case .notch: island(NotchShape(topRadius: geometry.topRadius(for: state), bottomRadius: geometry.bottomRadius(for: state)))
        case .island: island(PillShape(radius: geometry.bottomRadius(for: state)))
        }
    }

    private func island(_ shape: some Shape) -> some View {
        let state = machine.state, size = machine.size
        let glass = services.settings.theme == .liquidGlass && !state.isAtRest
        return ZStack(alignment: .top) { content }
            .frame(width: size.width, height: size.height, alignment: .top)
            .background { background(glass: glass) }
            .clipShape(shape)
            // The rim and the glow are always there and only fade. An inserted view would start
            // at the final size instead of moving with the shape.
            .overlay {
                // Bright at the bottom rim, gone where the shape meets the screen edge.
                shape.stroke(LinearGradient(colors: [.white.opacity(machine.geometry.mode == .notch ? 0 : 0.10), .white.opacity(0.32)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    .opacity(glass ? 1 : 0)
            }
            // Behind the black surface, so the light only shows around its edge.
            .background {
                let isLit = state == .siriAura && machine.showsAura
                SiriAuraView(mode: machine.geometry.mode, isActive: isLit, isLowPower: services.power.isLowPower,
                             topRadius: machine.geometry.topRadius(for: state), bottomRadius: machine.geometry.bottomRadius(for: state))
                    .padding(-SiriAuraView.margin)
                    .animation(NotchStateMachine.glow) { $0.opacity(isLit ? 1 : 0) }
            }
            .contentShape(shape)
            .onTapGesture { if !machine.state.isExpanded { machine.expand() } }
            .accessibilityAction(named: "Open DynamicNotch") { machine.expand() }
    }

    /// Opaque black next to the camera, slightly translucent further down when open.
    private func background(glass: Bool) -> some View {
        let isTranslucent = glass && machine.state.isExpanded
        return ZStack {
            if isTranslucent { BackdropBlur() }
            // One layer for every state, so the black never thins out while the size changes.
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.2),
                                   .init(color: .black.opacity(isTranslucent ? 0.78 : 1), location: 1)], startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder private var content: some View {
        let geometry = machine.geometry
        let inset = geometry.topRadius(for: machine.state)
        switch machine.state {
        case .idle, .siriAura:
            EmptyView()
        case .compact(let activity) where activity.kind == .recording:
            EmptyView()
        case .compact(let activity), .split(let activity, _):
            CompactPillView(activity: activity, cameraWidth: geometry.cameraWidth)
                .padding(.horizontal, inset)
                .frame(width: machine.size.width, height: machine.size.height)
                .id(activity.kind)
                .transition(IslandTransition())
        case .hud(let type):
            SystemHUDView(type: type, cameraWidth: geometry.cameraWidth)
                .padding(.horizontal, inset)
                .frame(width: machine.size.width, height: machine.size.height)
                .transition(IslandTransition())
        case .expanded(let tab):
            ExpandedView(machine: machine, tab: tab)
                .padding(.horizontal, inset)
                // Laid out at the final size, so the text does not reflow while the shape grows.
                .frame(width: machine.size.width, height: machine.size.height)
                .transition(IslandTransition())
        }
    }
}

private struct ExpandedView: View {
    @Environment(AppServices.self) private var services
    @Bindable var machine: NotchStateMachine
    let tab: NotchTab
    private var showsTimer: Bool { tab == .home && [.timer, .customTimer].contains(machine.panel) }

    var body: some View {
        VStack(spacing: 6) {
            header.frame(height: machine.geometry.headerHeight)
            ZStack {
                switch tab {
                case .home: HomeView(panel: $machine.panel).transition(IslandTransition())
                case .calendar: CalendarTabView().transition(IslandTransition())
                case .agents: AgentsView(ownsSwipes: $machine.ownsSwipes).transition(IslandTransition())
                case .reminders: RemindersView().transition(IslandTransition())
                case .shelf: ShelfView(turnsFiles: $machine.turnsFiles).transition(IslandTransition())
                }
            }
            .padding(.horizontal, ShelfZone.padding)
            .padding(.bottom, ShelfZone.bottomPadding)
        }
        .focusEffectDisabled()
        .onAppear { Haptics.prepareWheels() }
        .onDisappear { Haptics.releaseWheels() }
    }

    private var header: some View {
        HStack(spacing: 4) {
            ForEach(machine.tabs, id: \.self) { item in
                button(item.symbol, item.title, active: item == tab) { machine.expand(item) }
                    .overlay(alignment: .topTrailing) {
                        if item == .agents, item != tab, services.agents.unreadCount > 0 {
                            Circle().fill(.blue).frame(width: 6, height: 6).padding(4).allowsHitTesting(false)
                        }
                    }
                    .accessibilityValue(item == .agents && services.agents.unreadCount > 0 ? "\(services.agents.unreadCount) unread" : "")
                    .accessibilityAddTraits(item == tab ? .isSelected : [])
            }
            Spacer(minLength: machine.geometry.cameraWidth)
            MicMuteButton()
            button("timer", "Timer", active: showsTimer) {
                machine.panel = showsTimer ? .main : .timer
                machine.expand(.home)
            }
            button("gearshape.fill", "Settings", active: false) { machine.collapse(); services.showSettings() }
            button("power", "Quit DynamicNotch", active: false) { NSApp.terminate(nil) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
    }

    private func button(_ symbol: String, _ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(symbol: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? .white : .secondary)
                .frame(width: 34, height: 24)
                .background(.white.opacity(active ? 0.16 : 0), in: .capsule)
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: 12))
        // Otherwise the first one gets the keyboard, and its blue ring, as soon as a text field was used.
        .focusable(false)
        .accessibilityLabel(label)
        .help(label)
    }
}
