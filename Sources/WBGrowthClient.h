// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import "WBAccountStore.h"

NS_ASSUME_NONNULL_BEGIN

@interface WBGrowthOptions : NSObject
// 是否执行会消耗资源或不可逆的操作：补登卡、盲盒抽奖、Buddy 盲盒。默认 NO。
@property (nonatomic, assign) BOOL includeConsumables;
@end

@interface WBGrowthClient : NSObject
+ (instancetype)shared;

// 一键完成单账号每日可领任务：签到 + 旅行礼物/派出 + 成长任务 + 等级任务 +
// 礼包补偿 + 活动任务 + 连登兑换（可选：补登/抽奖/Buddy 盲盒）。
// progress 在每步完成时回调可读日志行；completion 在全部步骤结束后回调汇总。
- (void)completeDailyTasksForAccount:(WBAccount *)account
                             options:(WBGrowthOptions *)options
                            progress:(nullable void (^)(NSString *line))progress
                          completion:(void (^)(BOOL ok, NSString *summary, NSInteger creditsGained))completion;

// 对全部已启用账号依次执行一键任务。
- (void)completeDailyTasksForAllAccountsWithOptions:(WBGrowthOptions *)options
                                           progress:(nullable void (^)(WBAccount *account, NSString *line))progress
                                         completion:(void (^)(NSInteger successCount, NSInteger failCount, NSInteger totalCredits))completion;
@end

NS_ASSUME_NONNULL_END
