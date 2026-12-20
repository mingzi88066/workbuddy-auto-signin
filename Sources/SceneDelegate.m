// SPDX-License-Identifier: MIT
// Copyright (c) 2026 OwnGoal Studio
#import "SceneDelegate.h"
#import <os/log.h>
#import "RootViewController.h"

static os_log_t WBSceneLog(void) { static os_log_t log; static dispatch_once_t once; dispatch_once(&once, ^{ log = os_log_create("local.apelin.workbuddyautosignin", "scene"); }); return log; }

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    os_log(WBSceneLog(), "scene willConnect class=%{public}@", NSStringFromClass(scene.class));
    if (![scene isKindOfClass:UIWindowScene.class]) {
        return;
    }
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[RootViewController new]];
    [self.window makeKeyAndVisible];
    os_log(WBSceneLog(), "window visible root=%{public}@", NSStringFromClass(self.window.rootViewController.class));
}

@end
