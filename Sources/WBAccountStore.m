// SPDX-License-Identifier: MIT
#import "WBAccountStore.h"

@implementation WBAccount

- (instancetype)init {
    if ((self = [super init])) {
        _enabled = YES;
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.accountId forKey:@"accountId"];
    [coder encodeObject:self.phone forKey:@"phone"];
    [coder encodeObject:self.nickname forKey:@"nickname"];
    [coder encodeObject:self.accessToken forKey:@"accessToken"];
    [coder encodeObject:self.refreshToken forKey:@"refreshToken"];
    [coder encodeObject:self.enterpriseId forKey:@"enterpriseId"];
    [coder encodeObject:self.domain forKey:@"domain"];
    [coder encodeDouble:self.expiresAt forKey:@"expiresAt"];
    [coder encodeDouble:self.lastRunAt forKey:@"lastRunAt"];
    [coder encodeObject:self.lastResult forKey:@"lastResult"];
    [coder encodeObject:self.lastMessage forKey:@"lastMessage"];
    [coder encodeInteger:self.credit forKey:@"credit"];
    [coder encodeInteger:self.balance forKey:@"balance"];
    [coder encodeBool:self.creditFetched forKey:@"creditFetched"];
    [coder encodeBool:self.balanceFetched forKey:@"balanceFetched"];
    [coder encodeBool:self.enabled forKey:@"enabled"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _accountId = [coder decodeObjectOfClass:NSString.class forKey:@"accountId"] ?: @"";
        _phone = [coder decodeObjectOfClass:NSString.class forKey:@"phone"] ?: @"";
        _nickname = [coder decodeObjectOfClass:NSString.class forKey:@"nickname"] ?: @"";
        _accessToken = [coder decodeObjectOfClass:NSString.class forKey:@"accessToken"] ?: @"";
        _refreshToken = [coder decodeObjectOfClass:NSString.class forKey:@"refreshToken"] ?: @"";
        _enterpriseId = [coder decodeObjectOfClass:NSString.class forKey:@"enterpriseId"];
        _domain = [coder decodeObjectOfClass:NSString.class forKey:@"domain"];
        _expiresAt = [coder decodeDoubleForKey:@"expiresAt"];
        _lastRunAt = [coder decodeDoubleForKey:@"lastRunAt"];
        _lastResult = [coder decodeObjectOfClass:NSString.class forKey:@"lastResult"];
        _lastMessage = [coder decodeObjectOfClass:NSString.class forKey:@"lastMessage"];
        _credit = [coder decodeIntegerForKey:@"credit"];
        _balance = [coder decodeIntegerForKey:@"balance"];
        _creditFetched = [coder decodeBoolForKey:@"creditFetched"];
        _balanceFetched = [coder decodeBoolForKey:@"balanceFetched"];
        _enabled = [coder decodeBoolForKey:@"enabled"];
    }
    return self;
}

@end

@implementation WBAccountStore {
    NSMutableArray<WBAccount *> *_accounts;
    NSString *_path;
}

+ (instancetype)shared {
    static WBAccountStore *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [WBAccountStore new]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _accounts = [NSMutableArray new];
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject]
            ?: NSTemporaryDirectory();
        _path = [docs stringByAppendingPathComponent:@"wb_accounts.plist"];
        [self load];
    }
    return self;
}

- (void)load {
    NSData *data = [NSData dataWithContentsOfFile:_path];
    if (data.length == 0) {
        return;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSArray *items = [NSKeyedUnarchiver unarchiveObjectWithData:data];
#pragma clang diagnostic pop
    if ([items isKindOfClass:NSArray.class]) {
        for (id item in items) {
            if ([item isKindOfClass:WBAccount.class]) {
                [_accounts addObject:item];
            }
        }
    }
}

- (NSArray<WBAccount *> *)accounts {
    @synchronized (self) {
        return [_accounts copy];
    }
}

- (WBAccount *)accountWithId:(NSString *)accountId {
    @synchronized (self) {
        for (WBAccount *account in _accounts) {
            if ([account.accountId isEqualToString:accountId]) {
                return account;
            }
        }
        return nil;
    }
}

- (void)addOrUpdateAccount:(WBAccount *)account {
    @synchronized (self) {
        WBAccount *existing = [self accountWithId:account.accountId];
        if (existing == nil) {
            [_accounts addObject:account];
        } else {
            if (account.phone.length > 0) existing.phone = account.phone;
            if (account.nickname.length > 0) existing.nickname = account.nickname;
            if (account.accessToken.length > 0) existing.accessToken = account.accessToken;
            if (account.refreshToken.length > 0) existing.refreshToken = account.refreshToken;
            if (account.enterpriseId.length > 0) existing.enterpriseId = account.enterpriseId;
            if (account.domain.length > 0) existing.domain = account.domain;
            existing.enabled = account.enabled;
            if (account.expiresAt > 0) existing.expiresAt = account.expiresAt;
            if (account.lastRunAt > 0) existing.lastRunAt = account.lastRunAt;
            if (account.lastResult.length > 0) existing.lastResult = account.lastResult;
            if (account.lastMessage.length > 0) existing.lastMessage = account.lastMessage;
            if (account.credit > 0 || account.creditFetched) {
                existing.credit = account.credit;
                existing.creditFetched = YES;
            }
            if (account.balance > 0 || account.balanceFetched) {
                existing.balance = account.balance;
                existing.balanceFetched = YES;
            }
        }
    }
    [self save];
}

- (void)removeAccountWithId:(NSString *)accountId {
    @synchronized (self) {
        WBAccount *existing = [self accountWithId:accountId];
        if (existing) {
            [_accounts removeObject:existing];
        }
    }
    [self save];
}

- (void)save {
    NSArray *snapshot;
    @synchronized (self) {
        snapshot = [_accounts copy];
    }
    NSData *data = nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    data = [NSKeyedArchiver archivedDataWithRootObject:snapshot];
#pragma clang diagnostic pop
    [data writeToFile:_path atomically:YES];
}

@end
