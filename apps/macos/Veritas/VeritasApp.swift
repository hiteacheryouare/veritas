import SwiftUI
import VeritasMacUI

@main
struct VeritasApp: App {
	@NSApplicationDelegateAdaptor(VeritasAppDelegate.self) private var delegate

	var body: some Scene {
		VeritasScenes()
	}
}
