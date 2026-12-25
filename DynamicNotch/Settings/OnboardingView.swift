import SwiftUI

struct OnboardingView: View {
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                Text("DynamicNotch").font(.title.bold())
                Text("Hover over the notch to open it. Drag a file to reach the shelf.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.top, 24)
            .padding(.horizontal, 32)
            Form { PermissionRows() }.formStyle(.grouped).scrollDisabled(true)
            Button("Get Started", action: onFinish).keyboardShortcut(.defaultAction).controlSize(.large).padding(.bottom, 24)
        }
        .frame(width: 440, height: 440)
    }
}
