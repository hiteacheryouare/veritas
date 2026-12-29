#import <Carbon/Carbon.h>
#import <pthread.h>

/// Carbon takes the first thread that asks for its event loop as the main thread. When a test's
/// condition asks from another thread, macOS can later mistake a ViewBridge reply's thread for the main
/// one and stop the process. The bundle runs this as it loads, before any suite.
__attribute__((constructor)) static void claimMainEventLoop(void) {
	if (pthread_main_np()) {
		(void)GetCurrentEventLoop();
	}
}
