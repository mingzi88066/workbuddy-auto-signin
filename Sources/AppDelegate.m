// SPDX-License-Identifier: MIT
#import "AppDelegate.h"
#import <os/log.h>
#import "WBSigninClient.h"
#import "WBAccountStore.h"

static os_log_t WBAppLog(void) { static os_log_t log; static dispatch_once_t once; dispatch_once(&once, ^{ log = os_log_create("local.apelin.workbuddyautosignin", "app"); }); return log; }

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    os_log(WBAppLog(), "didFinishLaunching");
    return YES;
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    os_log(WBAppLog(), "willEnterForeground");
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"WB_AUTO_SIGNIN"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [WBSigninClient signInAllAccountsIfDue];
        });
    }
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    os_log(WBAppLog(), "didBecomeActive");
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"WB_AUTO_SIGNIN"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [WBSigninClient signInAllAccountsIfDue];
        });
    }
}

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options {
    os_log(WBAppLog(), "configForConnecting role=%{public}@", connectingSceneSession.role);
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
}

@end
