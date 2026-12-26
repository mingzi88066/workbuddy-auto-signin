// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import "WBAccountStore.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^WBCompletion)(BOOL ok, NSString *message, NSDictionary *_Nullable payload);

@interface WBSigninClient : NSObject
+ (instancetype)shared;

// Login flow
- (void)sendSMSCodeForPhone:(NSString *)phone completion:(WBCompletion)completion;
- (void)loginWithPhone:(NSString *)phone
                 code:(NSString *)code
           completion:(void (^)(BOOL ok, WBAccount *_Nullable account, NSString *message))completion;

// Check-in for one account
- (void)signInAccount:(WBAccount *)account completion:(WBCompletion)completion;

// All enabled accounts, sequentially
- (void)signInAllAccountsWithProgress:(nullable void (^)(WBAccount *account, BOOL ok, NSString *message))progress
                           completion:(void (^)(NSInteger successCount, NSInteger failCount))completion;

+ (BOOL)signInAllAccountsIfDue;
- (void)fetchUserProfileWithAccount:(WBAccount *)account
                         completion:(void (^)(BOOL ok, NSDictionary *_Nullable data, NSString *message))completion;
- (void)fetchCreditBalanceWithAccount:(WBAccount *)account
                            completion:(void (^)(BOOL ok, NSInteger balance, NSString *message))completion;
// 统一的鉴权请求头，供每日任务模块复用
- (NSDictionary<NSString *, NSString *> *)headersForAccount:(WBAccount *)account;
@end

NS_ASSUME_NONNULL_END
