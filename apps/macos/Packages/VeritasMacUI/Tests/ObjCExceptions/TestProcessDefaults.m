#import <Foundation/Foundation.h>

/// A focused text field makes macOS open a view from another process for AutoFill, and a late message
/// about one can crash the tests through ViewBridge. The bundle runs this as it loads, before any suite,
/// and registered defaults last only as long as this process.
__attribute__((constructor)) static void registerTestProcessDefaults(void) {
	@autoreleasepool {
		[NSUserDefaults.standardUserDefaults registerDefaults:@{
			@"NSAutoFillHeuristicsEnabled": @NO,
			@"TSMLanguageIndicatorEnabled": @NO
		}];
	}
}
