// SPDX-License-Identifier: MIT
#import "WBAccountStore.h"
#import <mach-o/dyld.h>
#import <dlfcn.h>

static NSString *WBExtractJBRoot(NSString *s) {
    if (s.length == 0) return nil;
    NSRange r = [s rangeOfString:@".jbroot-"];
    if (r.location == NSNotFound) return nil;
    NSRange tail = [s rangeOfString:@"/" options:0 range:NSMakeRange(r.location, s.length - r.location)];
    return tail.location == NSNotFound ? s : [s substringToIndex:tail.location];
}

static NSString *WBJBRootPath(void) {
    NSMutableArray<NSString *> *sources = [NSMutableArray new];
    Dl_info info;
    if (dladdr((void *)WBJBRootPath, &info) && info.dli_fname) {
        [sources addObject:[NSString stringWithUTF8String:info.dli_fname]];
    }
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *n = _dyld_get_image_name(i);
        if (n) [sources addObject:[NSString stringWithUTF8String:n]];
    }
    if (NSBundle.mainBundle.executablePath) [sources addObject:NSBundle.mainBundle.executablePath];
    if (NSBundle.mainBundle.bundlePath) [sources addObject:NSBundle.mainBundle.bundlePath];
    if (NSHomeDirectory()) [sources addObject:NSHomeDirectory()];
    const char *env = getenv("JBROOT");
    if (env) [sources addObject:[NSString stringWithUTF8String:env]];
    for (NSString *s in sources) {
        NSString *jb = WBExtractJBRoot(s);
        if (jb.length) return jb;
    }
    NSString *bundleRoot = @"/var/containers/Bundle/Application";
    NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:bundleRoot error:nil];
    for (NSString *it in items) {
        if ([it hasPrefix:@".jbroot-"]) return [bundleRoot stringByAppendingPathComponent:it];
    }
    return nil;
}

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
    NSString *_lastDiag;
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
        NSMutableArray<NSString *> *candidates = [NSMutableArray new];
        NSString *jb = WBJBRootPath();
        if (jb.length) [candidates addObject:[jb stringByAppendingPathComponent:@"var/mobile/Documents/wb_accounts.plist"]];
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        if (docs.length) [candidates addObject:[docs stringByAppendingPathComponent:@"wb_accounts.plist"]];
        [candidates addObject:@"/var/mobile/Documents/wb_accounts.plist"];
        [candidates addObject:@"/private/var/mobile/Documents/wb_accounts.plist"];
        _path = candidates.firstObject ?: [NSTemporaryDirectory() stringByAppendingPathComponent:@"wb_accounts.plist"];
        [self loadWithCandidates:candidates];
    }
    return self;
}

- (void)load {
    [self loadWithCandidates:@[_path]];
}

- (void)loadWithCandidates:(NSArray<NSString *> *)candidates {
    NSMutableString *diag = [NSMutableString stringWithFormat:@"jbroot=%@ bundle=%@ exe=%@\n",
                             WBJBRootPath() ?: @"(nil)",
                             NSBundle.mainBundle.bundlePath ?: @"(nil)",
                             NSBundle.mainBundle.executablePath ?: @"(nil)"];
    for (NSString *cand in candidates) {
        NSData *data = [NSData dataWithContentsOfFile:cand];
        [diag appendFormat:@"cand=%@ bytes=%lu\n", cand, (unsigned long)data.length];
        if (data.length == 0) continue;
        NSMutableArray<WBAccount *> *loaded = [NSMutableArray new];
        @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            id items = [NSKeyedUnarchiver unarchiveObjectWithData:data];
#pragma clang diagnostic pop
            [diag appendFormat:@"  unarchive=%@\n", NSStringFromClass([items class])];
            if ([items isKindOfClass:NSArray.class]) {
                for (id item in (NSArray *)items) {
                    if ([item isKindOfClass:WBAccount.class]) [loaded addObject:item];
                }
            }
        } @catch (NSException *e) {
            [diag appendFormat:@"  exception=%@: %@\n", e.name, e.reason];
        }
        [diag appendFormat:@"  loaded=%lu\n", (unsigned long)loaded.count];
        if (loaded.count > 0) {
            _path = cand;
            [_accounts removeAllObjects];
            [_accounts addObjectsFromArray:loaded];
            break;
        }
    }
    [diag appendFormat:@"FINAL_PATH=%@ COUNT=%lu\n", _path, (unsigned long)_accounts.count];
    _lastDiag = [diag copy];
    NSLog(@"[WBACCT] %@", diag);
    [self writeDiag:diag];
}

- (NSString *)debugSummary {
    return _lastDiag ?: @"(no diag)";
}

- (void)writeDiag:(NSString *)text {
    NSString *dir = [_path stringByDeletingLastPathComponent];
    [text writeToFile:[dir stringByAppendingPathComponent:@"wb_load_debug.txt"]
           atomically:NO encoding:NSUTF8StringEncoding error:nil];
    [text writeToFile:@"/tmp/wb_load_debug.txt" atomically:NO encoding:NSUTF8StringEncoding error:nil];
    NSString *jb = WBJBRootPath();
    if (jb.length) {
        [text writeToFile:[jb stringByAppendingPathComponent:@"var/mobile/Documents/wb_load_debug.txt"]
               atomically:NO encoding:NSUTF8StringEncoding error:nil];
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
