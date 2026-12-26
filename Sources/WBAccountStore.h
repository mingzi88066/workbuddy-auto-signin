// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WBAccount : NSObject <NSCoding>
@property (nonatomic, copy) NSString *accountId;   // stable uid used as key
@property (nonatomic, copy) NSString *phone;
@property (nonatomic, copy) NSString *nickname;
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, copy) NSString *refreshToken;
@property (nonatomic, copy) NSString *enterpriseId;
@property (nonatomic, copy) NSString *domain;
@property (nonatomic, assign) NSTimeInterval expiresAt;
@property (nonatomic, assign) NSTimeInterval lastRunAt;
@property (nonatomic, copy) NSString *lastResult;
@property (nonatomic, copy) NSString *lastMessage;
@property (nonatomic, assign) NSInteger credit;
@property (nonatomic, assign) NSInteger balance;
@property (nonatomic, assign) BOOL creditFetched;
@property (nonatomic, assign) BOOL balanceFetched;
@property (nonatomic, assign) BOOL enabled;
@end

@interface WBAccountStore : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<WBAccount *> *accounts;
- (nullable WBAccount *)accountWithId:(NSString *)accountId;
- (void)addOrUpdateAccount:(WBAccount *)account;
- (void)removeAccountWithId:(NSString *)accountId;
- (void)save;
- (NSString *)debugSummary;
@end

NS_ASSUME_NONNULL_END
