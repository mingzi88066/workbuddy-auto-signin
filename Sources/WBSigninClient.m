// SPDX-License-Identifier: MIT
#import "WBSigninClient.h"

static NSString *const kWBEndpoint = @"https://copilot.tencent.com";
static NSString *const kWBDefaultDomain = @"copilot.tencent.com";

@interface WBSigninClient ()
- (void)fetchCreditBalanceWithAccount:(WBAccount *)account
                                hosts:(NSArray<NSString *> *)hosts
                                index:(NSInteger)index
                           completion:(void (^)(BOOL ok, NSInteger balance, NSString *message))completion;
@end

@implementation WBSigninClient

+ (instancetype)shared {
    static WBSigninClient *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [WBSigninClient new]; });
    return shared;
}

#pragma mark - HTTP helpers

- (NSURLSessionDataTask *)postPath:(NSString *)path
                              body:(NSDictionary *)body
                           headers:(nullable NSDictionary<NSString *, NSString *> *)headers
                        completion:(void (^)(NSInteger status, id _Nullable json, NSString *_Nullable errorText))completion {
    NSURL *url = [NSURL URLWithString:[kWBEndpoint stringByAppendingString:path]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 20;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    for (NSString *key in headers) {
        [request setValue:headers[key] forHTTPHeaderField:key];
    }
    NSData *payload = body ? [NSJSONSerialization dataWithJSONObject:body options:0 error:nil] : [NSData data];
    request.HTTPBody = payload ?: [NSData data];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            id json = nil;
            if (data.length > 0) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(status, json, error.localizedDescription);
            });
        }];
    [task resume];
    return task;
}

- (BOOL)isSuccessCode:(nullable id)code {
    if ([code isKindOfClass:NSNumber.class]) {
        return [(NSNumber *)code integerValue] == 0;
    }
    if ([code isKindOfClass:NSString.class]) {
        return [(NSString *)code integerValue] == 0;
    }
    return NO;
}

- (nullable NSString *)stringFromKeys:(NSArray<NSString *> *)keys inDictionary:(nullable NSDictionary *)dict {
    if (![dict isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    for (NSString *key in keys) {
        id value = dict[key];
        if ([value isKindOfClass:NSString.class] && [(NSString *)value length] > 0) {
            return value;
        }
        if ([value isKindOfClass:NSNumber.class]) {
            return [(NSNumber *)value stringValue];
        }
    }
    return nil;
}

- (nullable NSDictionary *)dataDictionaryIn:(nullable id)json {
    if (![json isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    id data = ((NSDictionary *)json)[@"data"];
    if ([data isKindOfClass:NSDictionary.class]) {
        return data;
    }
    if ([data isKindOfClass:NSString.class]) {
        NSData *raw = [(NSString *)data dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
        if ([parsed isKindOfClass:NSDictionary.class]) {
            return parsed;
        }
    }
    return nil;
}

- (NSString *)errorTextFrom:(nullable id)json status:(NSInteger)status fallback:(nullable NSString *)fallback {
    if ([json isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = json;
        NSDictionary *dataDict = [self dataDictionaryIn:json];
        NSArray *sources = dataDict ? @[ dataDict, dict ] : @[ dict ];
        for (NSDictionary *source in sources) {
            for (NSString *key in @[ @"msg", @"error_msg", @"error_description", @"error", @"message" ]) {
                id value = source[key];
                if ([value isKindOfClass:NSString.class] && [(NSString *)value length] > 0) {
                    NSString *msg = value;
                    if ([key isEqualToString:@"error"] && [msg isEqualToString:@"invalid_token"]) {
                        continue;
                    }
                    return msg;
                }
            }
        }
    }
    if (fallback.length > 0) {
        return fallback;
    }
    return [NSString stringWithFormat:@"HTTP %ld", (long)status];
}

#pragma mark - Login

- (void)sendSMSCodeForPhone:(NSString *)phone completion:(WBCompletion)completion {
    NSString *normalized = [phone stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (normalized.length == 0) {
        completion(NO, @"请输入手机号", nil);
        return;
    }
    [self postPath:@"/v2/plugin/login/send-sms"
              body:@{ @"phone": normalized }
           headers:nil
        completion:^(NSInteger status, id json, NSString *errorText) {
            BOOL ok = status == 200 && [self isSuccessCode:json[@"code"]];
            NSDictionary *data = [self dataDictionaryIn:json];
            NSMutableDictionary *payload = [NSMutableDictionary dictionary];
            if ([json isKindOfClass:NSDictionary.class] && [json[@"data"] isKindOfClass:NSDictionary.class]) {
                [payload addEntriesFromDictionary:json[@"data"]];
            }
            if (ok) {
                NSString *message = [self stringFromKeys:@[ @"expires_in" ] inDictionary:data];
                completion(YES, message ? [NSString stringWithFormat:@"验证码已发送，%@ 秒内有效", message] : @"验证码已发送", payload);
            } else {
                completion(NO, [self errorTextFrom:json status:status fallback:errorText], payload);
            }
        }];
}

- (void)loginWithPhone:(NSString *)phone
                  code:(NSString *)code
            completion:(void (^)(BOOL ok, WBAccount *_Nullable account, NSString *message))completion {
    NSString *normalizedPhone = [phone stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *normalizedCode = [code stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (normalizedPhone.length == 0 || normalizedCode.length == 0) {
        completion(NO, nil, @"请输入手机号和验证码");
        return;
    }
    NSDictionary *body = @{ @"login_method": @"phone", @"phone": normalizedPhone, @"sms_code": normalizedCode };
    [self postPath:@"/v2/plugin/login/token"
              body:body
           headers:nil
        completion:^(NSInteger status, id json, NSString *errorText) {
            NSDictionary *data = [self dataDictionaryIn:json];
            NSDictionary *root = [json isKindOfClass:NSDictionary.class] ? json : nil;
            NSDictionary *candidates = data ?: root;
            NSString *token = [self stringFromKeys:@[ @"access_token", @"accessToken", @"token" ] inDictionary:candidates];
            if (token.length == 0 && root) {
                token = [self stringFromKeys:@[ @"access_token", @"accessToken", @"token" ] inDictionary:root];
            }
            if (status != 200 || token.length == 0) {
                completion(NO, nil, [self errorTextFrom:json status:status fallback:status == 200 ? @"登录响应缺少 token" : errorText]);
                return;
            }
            WBAccount *account = [WBAccount new];
            NSString *refresh = [self stringFromKeys:@[ @"refresh_token", @"refreshToken" ] inDictionary:candidates];
            NSString *uid = [self stringFromKeys:@[ @"user_id", @"userId", @"uid", @"account_id", @"accountId" ] inDictionary:candidates];
            NSString *enterprise = [self stringFromKeys:@[ @"enterprise_id", @"enterpriseId", @"corp_id", @"corpId" ] inDictionary:candidates];
            NSString *domain = [self stringFromKeys:@[ @"domain" ] inDictionary:candidates];
            NSString *nickname = [self stringFromKeys:@[ @"nickname", @"name", @"user_name" ] inDictionary:candidates];
            account.phone = normalizedPhone;
            account.nickname = nickname ?: normalizedPhone;
            account.accessToken = token;
            account.refreshToken = refresh ?: @"";
            account.enterpriseId = enterprise ?: @"";
            account.domain = domain ?: kWBDefaultDomain;
            account.accountId = uid.length > 0 ? uid : normalizedPhone;
            NSNumber *expiresIn = candidates[@"expires_in"] ?: candidates[@"expiresIn"];
            if ([expiresIn isKindOfClass:NSNumber.class]) {
                account.expiresAt = [[NSDate date] timeIntervalSince1970] + expiresIn.doubleValue;
            }
            account.enabled = YES;
            [[WBAccountStore shared] addOrUpdateAccount:account];
            completion(YES, [[WBAccountStore shared] accountWithId:account.accountId] ?: account, @"登录成功");
        }];
}

#pragma mark - Check-in

- (NSDictionary *)headersForAccount:(WBAccount *)account {
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    headers[@"Authorization"] = [@"Bearer " stringByAppendingString:account.accessToken ?: @""];
    headers[@"User-Agent"] = @"WorkBuddy";
    headers[@"X-User-Id"] = account.accountId ?: @"";
    headers[@"X-Domain"] = account.domain.length > 0 ? account.domain : kWBDefaultDomain;
    if (account.enterpriseId.length > 0) {
        headers[@"X-Enterprise-Id"] = account.enterpriseId;
        headers[@"X-Tenant-Id"] = account.enterpriseId;
    }
    return headers;
}

// GET/POST generic helper used to validate token and fetch profile.
- (void)request:(NSString *)path
         method:(NSString *)method
          body:(nullable NSDictionary *)body
         token:(nullable NSString *)token
     account:(nullable WBAccount *)account
  completion:(void (^)(NSInteger status, id _Nullable json))completion {
    NSURL *url = [NSURL URLWithString:[kWBEndpoint stringByAppendingString:path]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    request.timeoutInterval = 15;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (body) {
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    NSDictionary *headers = account ? [self headersForAccount:account] : nil;
    if (token.length > 0) {
        [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    }
    for (NSString *key in headers) {
        [request setValue:headers[key] forHTTPHeaderField:key];
    }
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            (void)error;
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            id json = nil;
            if (data.length > 0) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            }
            dispatch_async(dispatch_get_main_queue(), ^{ completion(status, json); });
        }] resume];
}

- (void)fetchUserProfileWithAccount:(WBAccount *)account completion:(void (^)(BOOL ok, NSDictionary *_Nullable data, NSString *message))completion {
    [self request:@"/v2/user/profile" method:@"GET" body:nil token:nil account:account completion:^(NSInteger status, id json) {
        if (status == 200 && [json isKindOfClass:NSDictionary.class]) {
            NSDictionary *data = [self dataDictionaryIn:json] ?: json;
            completion(YES, data, @"OK");
        } else {
            completion(NO, nil, [self errorTextFrom:json status:status fallback:nil]);
        }
    }];
}

- (NSInteger)integerFrom:(id)value found:(BOOL *)found {
    if (found) *found = NO;
    if ([value isKindOfClass:NSNumber.class]) {
        if (found) *found = YES;
        return [(NSNumber *)value integerValue];
    }
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (text.length > 0 && [text respondsToSelector:@selector(integerValue)]) {
            if (found) *found = YES;
            return [text integerValue];
        }
    }
    return 0;
}

// Search a JSON tree breadth-first for the first numeric value under a key that
// looks like a credit balance (by name), skipping obviously unrelated keys.
- (NSInteger)findBalanceInJSON:(id)node found:(BOOL *)found {
    if (found) *found = NO;
    if (![node isKindOfClass:NSDictionary.class]) {
        return 0;
    }
    NSArray<NSString *> *preferred = @[
        @"available", @"available_credit", @"availableCredit", @"remaining_credit", @"remainingCredit",
        @"remaining", @"remain", @"balance", @"credit_balance", @"creditBalance",
        @"points", @"points_balance", @"creditsLeft", @"totalCredits", @"total_credits", @"totalCredit", @"total_credit"
    ];
    NSArray<NSString *> *excluded = @[ @"limit", @"quota", @"used", @"usedCredits", @"used_credits", @"expired", @"frozen", @"gift_num" ];
    // Pass 1: preferred keys, direct and one level deep.
    for (NSString *key in preferred) {
        for (id k in [(NSDictionary *)node keyEnumerator]) {
            if (![k isKindOfClass:NSString.class]) continue;
            NSString *name = k;
            BOOL match = [name isEqualToString:key]
                || [name.lowercaseString isEqualToString:key.lowercaseString];
            if (!match) continue;
            id value = ((NSDictionary *)node)[k];
            if ([value isKindOfClass:NSDictionary.class]) {
                for (NSString *inner in @[ @"available", @"balance", @"credit", @"value", @"remaining", @"points", @"total" ]) {
                    id v2 = ((NSDictionary *)value)[inner];
                    if ([v2 isKindOfClass:NSNumber.class]) {
                        if (found) *found = YES;
                        return [v2 integerValue];
                    }
                }
                continue;
            }
            if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]) {
                if (found) *found = YES;
                return [self integerFrom:value found:nil];
            }
        }
    }
    // Pass 2: any key containing credit/point/balance that is numeric and not excluded.
    for (id k in [(NSDictionary *)node keyEnumerator]) {
        if (![k isKindOfClass:NSString.class]) continue;
        NSString *lower = [(NSString *)k lowercaseString];
        BOOL excludedKey = NO;
        for (NSString *ex in excluded) {
            if ([lower containsString:ex.lowercaseString]) { excludedKey = YES; break; }
        }
        if (excludedKey) continue;
        if ([lower containsString:@"credit"] || [lower containsString:@"point"] || [lower containsString:@"balance"] || [lower containsString:@"remain"]) {
            id value = ((NSDictionary *)node)[k];
            if ([value isKindOfClass:NSNumber.class]) {
                if (found) *found = YES;
                return [value integerValue];
            }
            if ([value isKindOfClass:NSString.class]) {
                BOOL ok = NO;
                NSInteger v = [self integerFrom:value found:&ok];
                if (ok) {
                    if (found) *found = YES;
                    return v;
                }
            }
        }
    }
    // Pass 3: recurse into dictionaries and arrays (depth-limited).
    for (id k in [(NSDictionary *)node keyEnumerator]) {
        id value = ((NSDictionary *)node)[k];
        if ([value isKindOfClass:NSDictionary.class]) {
            BOOL innerFound = NO;
            NSInteger v = [self findBalanceInJSON:value found:&innerFound];
            if (innerFound) {
                if (found) *found = YES;
                return v;
            }
        } else if ([value isKindOfClass:NSArray.class]) {
            for (id item in (NSArray *)value) {
                if ([item isKindOfClass:NSDictionary.class]) {
                    BOOL innerFound = NO;
                    NSInteger v = [self findBalanceInJSON:item found:&innerFound];
                    if (innerFound) {
                        if (found) *found = YES;
                        return v;
                    }
                }
            }
        }
    }
    return 0;
}

- (void)fetchCreditBalanceWithAccount:(WBAccount *)account completion:(void (^)(BOOL ok, NSInteger balance, NSString *message))completion {
    if (account.accessToken.length == 0) {
        completion(NO, 0, @"缺少登录凭据，请重新登录");
        return;
    }
    // 与签到/成长中心同源接口；主域失败时回退网页版域名。
    [self fetchCreditBalanceWithAccount:account
                                 hosts:@[ kWBEndpoint, @"https://www.workbuddy.cn" ]
                                 index:0
                            completion:completion];
}

- (void)fetchCreditBalanceWithAccount:(WBAccount *)account
                                hosts:(NSArray<NSString *> *)hosts
                                index:(NSInteger)index
                           completion:(void (^)(BOOL ok, NSInteger balance, NSString *message))completion {
    if (index >= hosts.count) {
        completion(NO, account.balance, @"积分查询失败：所有接口均未返回可用结果");
        return;
    }
    // 复用账号完整鉴权头（X-User-Id / X-Domain / X-Enterprise-Id / X-Tenant-Id），否则多账号/企业账号会被拒。
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithDictionary:[self headersForAccount:account]];
    headers[@"X-Client-Platform"] = @"workbuddy";
    headers[@"Language"] = @"zh-CN";

    NSURL *url = [NSURL URLWithString:[hosts[index] stringByAppendingString:@"/billing/meter/get-user-resource-summary"]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 15;
    req.HTTPBody = [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    for (NSString *key in headers) {
        [req setValue:headers[key] forHTTPHeaderField:key];
    }
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id json = nil;
        if (data.length > 0) {
            json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *detail = nil;
            if (status != 200) {
                NSString *serverMsg = [self errorTextFrom:json status:status fallback:nil];
                NSString *hint = status == 401 ? @"，登录态可能已失效，请重新登录" : @"";
                detail = [NSString stringWithFormat:@"积分查询失败（HTTP %ld%@%@）", (long)status,
                          serverMsg.length > 0 ? [NSString stringWithFormat:@"：%@", serverMsg] : @"", hint];
            } else {
                NSDictionary *root = [json isKindOfClass:NSDictionary.class] ? json : nil;
                NSDictionary *dataDict = [self dataDictionaryIn:json] ?: root;
                if (!dataDict) {
                    detail = @"积分接口返回无法解析";
                } else {
                    id codeVal = root[@"code"] ?: dataDict[@"code"];
                    if ([codeVal isKindOfClass:NSNumber.class] && [codeVal integerValue] != 0) {
                        detail = [NSString stringWithFormat:@"积分查询失败：%@", [self errorTextFrom:json status:status fallback:@"查询失败"]];
                    } else {
                        BOOL found = NO;
                        NSInteger balance = 0;
                        // 1) TotalCredits 即剩余积分总额（与官方实现一致），同时兼容 data / root 与 JSON 字符串形态的 data。
                        id total = dataDict[@"TotalCredits"] ?: dataDict[@"totalCredits"] ?: dataDict[@"total_credits"]
                                ?: root[@"TotalCredits"] ?: root[@"totalCredits"] ?: root[@"total_credits"];
                        balance = [self integerFrom:total found:&found];
                        // 2) 兼容只有 Packages[].RemainCredits 的部署形态。
                        if (!found) {
                            NSArray *packages = dataDict[@"Packages"] ?: dataDict[@"packages"] ?: root[@"Packages"] ?: root[@"packages"];
                            if ([packages isKindOfClass:NSArray.class] && packages.count > 0) {
                                BOOL anyPackage = NO;
                                for (id item in packages) {
                                    if (![item isKindOfClass:NSDictionary.class]) continue;
                                    NSDictionary *pkg = item;
                                    BOOL f = NO;
                                    NSInteger remain = [self integerFrom:(pkg[@"RemainCredits"] ?: pkg[@"remainCredits"] ?: pkg[@"remain_credits"]) found:&f];
                                    if (f) { balance += remain; anyPackage = YES; }
                                }
                                found = anyPackage;
                            }
                        }
                        // 3) 最后做一次通用字段名兜底。
                        if (!found && json) {
                            balance = [self findBalanceInJSON:json found:&found];
                        }
                        if (found) {
                            account.balance = balance;
                            account.balanceFetched = YES;
                            [[WBAccountStore shared] addOrUpdateAccount:account];
                            completion(YES, balance, [NSString stringWithFormat:@"剩余积分 %ld", (long)balance]);
                            return;
                        }
                        detail = @"积分查询失败：响应未包含剩余积分字段";
                    }
                }
            }
            // 鉴权失败属登录态问题，换域名无意义，直接把具体原因返回给用户。
            if (status == 401 || status == 403) {
                completion(NO, account.balance, detail);
                return;
            }
            [self fetchCreditBalanceWithAccount:account hosts:hosts index:index + 1 completion:completion];
        });
    }] resume];
}

- (void)signInAccount:(WBAccount *)account completion:(WBCompletion)completion {
    if (account.accessToken.length == 0) {
        completion(NO, @"缺少登录凭据，请重新登录", nil);
        return;
    }
    NSDictionary *headers = [self headersForAccount:account];
    __block NSInteger statusCredit = 0;
    __block NSInteger statusBalance = 0;
    // 1. status (contains current credit/balance in some deployments).
    [self postPath:@"/v2/billing/meter/checkin-activity-status" body:@{} headers:headers
        completion:^(NSInteger status, id json, NSString *errorText) {
            if (status == 401 || status == 403) {
                completion(NO, [self errorTextFrom:json status:status fallback:errorText], nil);
                return;
            }
            NSDictionary *sdict = [self dataDictionaryIn:json];
            if (!sdict) {
                sdict = [json isKindOfClass:NSDictionary.class] ? (NSDictionary *)json : nil;
            }
            id sc = sdict[@"credit"] ?: sdict[@"today_credit"] ?: sdict[@"points"];
            id sb = sdict[@"balance"] ?: sdict[@"remain"] ?: sdict[@"remaining"] ?: sdict[@"balance_credit"] ?: sdict[@"credit_balance"];
            BOOL statusCreditFound = [sc respondsToSelector:@selector(integerValue)];
            BOOL statusBalanceFound = [sb respondsToSelector:@selector(integerValue)];
            if (statusCreditFound) statusCredit = [sc integerValue];
            if (statusBalanceFound) statusBalance = [sb integerValue];
            // 2. claim
            [self postPath:@"/v2/billing/meter/daily-checkin" body:@{} headers:headers
                completion:^(NSInteger cstatus, id cjson, NSString *cerror) {
                    NSDictionary *dict = [cjson isKindOfClass:NSDictionary.class] ? cjson : nil;
                    NSDictionary *data = [self dataDictionaryIn:cjson] ?: dict;
                    NSString *msg = [self stringFromKeys:@[ @"msg", @"message", @"error_msg" ] inDictionary:dict];
                    id creditVal = dict[@"credit"] ?: data[@"credit"] ?: data[@"today_credit"] ?: dict[@"today_credit"];
                    BOOL creditFound = statusCreditFound;
                    NSInteger credit = statusCredit;
                    if ([creditVal respondsToSelector:@selector(integerValue)]) {
                        credit = [creditVal integerValue];
                        creditFound = YES;
                    }
                    id balanceVal = dict[@"balance"] ?: dict[@"remain"] ?: dict[@"remaining"] ?: dict[@"balance_credit"]
                        ?: dict[@"credit_balance"] ?: data[@"balance"] ?: data[@"remain"]
                        ?: data[@"remaining"] ?: data[@"balance_credit"] ?: data[@"credit_balance"];
                    BOOL balanceFound = statusBalanceFound;
                    NSInteger balance = statusBalance;
                    if ([balanceVal respondsToSelector:@selector(integerValue)]) {
                        balance = [balanceVal integerValue];
                        balanceFound = YES;
                    }
                    BOOL already = NO;
                    if (cstatus == 409) {
                        already = YES;
                    } else if (cstatus == 400 && dict[@"code"] != nil && [dict[@"code"] integerValue] == 10001) {
                        already = YES;
                    } else if (cstatus == 429) {
                        already = YES;
                    }
                    BOOL explicitSuccess = NO;
                    if (cstatus == 200) {
                        id successVal = dict[@"success"] ?: data[@"success"];
                        id codeVal = dict[@"code"] ?: data[@"code"];
                        BOOL codeZero = NO;
                        if ([codeVal isKindOfClass:NSNumber.class]) {
                            codeZero = [codeVal integerValue] == 0;
                        } else if ([codeVal isKindOfClass:NSString.class] && [codeVal length] > 0) {
                            codeZero = [codeVal integerValue] == 0;
                        }
                        BOOL successTrue = [successVal isKindOfClass:NSNumber.class] && [successVal boolValue];
                        BOOL statusOk = [dict[@"status"] isKindOfClass:NSString.class]
                            && ([(NSString *)dict[@"status"] isEqualToString:@"ok"]
                                || [(NSString *)dict[@"status"] isEqualToString:@"success"]);
                        BOOL claimed = [dict[@"already_checkin"] isKindOfClass:NSNumber.class] && [dict[@"already_checkin"] boolValue];
                        if (claimed) already = YES;
                        if (codeZero || successTrue || statusOk || credit > 0) {
                            explicitSuccess = YES;
                        }
                    }
                    BOOL ok = explicitSuccess || already;
                    if (already && credit > 0) {
                        // Already checked in; do not present today's accumulated credit as newly awarded.
                        credit = 0;
                    }
                    NSString *report = nil;
                    if (!ok) {
                        report = [self errorTextFrom:cjson status:cstatus fallback:cerror];
                        if (cstatus == 200 && report.length == 0) {
                            report = @"签到响应未确认成功";
                        }
                    } else if (already) {
                        report = msg.length > 0 ? msg : @"今日已签到（本次未新增积分）";
                    } else if (credit > 0) {
                        report = [NSString stringWithFormat:@"签到成功，获得 %ld 积分", (long)credit];
                    } else {
                        report = msg.length > 0 ? msg : @"签到成功";
                    }
                    account.lastRunAt = [[NSDate date] timeIntervalSince1970];
                    account.lastResult = ok ? (already ? @"ALREADY" : @"CLAIMED") : @"FAILED";
                    if (creditFound) {
                        account.credit = credit;
                        account.creditFetched = YES;
                    }
                    if (balanceFound) {
                        account.balance = balance;
                        account.balanceFetched = YES;
                    }
                    account.lastMessage = report;
                    [[WBAccountStore shared] addOrUpdateAccount:account];
                    completion(ok, report, @{ @"credit": @(credit), @"balance": @(balance) });
                }];
        }];
}

- (void)signInAllAccountsWithProgress:(void (^)(WBAccount *account, BOOL ok, NSString *message))progress
                           completion:(void (^)(NSInteger successCount, NSInteger failCount))completion {
    NSArray<WBAccount *> *all = [WBAccountStore shared].accounts;
    NSMutableArray<WBAccount *> *accounts = [NSMutableArray array];
    for (WBAccount *account in all) {
        if (account.enabled) {
            [accounts addObject:account];
        }
    }
    __block NSInteger success = 0, fail = 0;
    __block NSUInteger index = 0;
    __block __weak id weakObject = self;
    __block void (^next)(void) = nil;
    void (^strongNext)(void) = nil;
    strongNext = [^{
        if (index >= accounts.count) {
            if (completion) {
                completion(success, fail);
            }
            return;
        }
        WBAccount *account = accounts[index++];
        WBSigninClient *client = weakObject;
        if (client == nil) {
            if (completion) {
                completion(success, fail);
            }
            return;
        }
        [client signInAccount:account completion:^(BOOL ok, NSString *message, NSDictionary *payload) {
            (void)payload;
            if (ok) success++; else fail++;
            if (progress) progress(account, ok, message);
            if (next) next();
        }];
    } copy];
    next = strongNext;
    strongNext = nil;
    if (next) next();
}

+ (BOOL)signInAllAccountsIfDue {
    // Run if any enabled account has not run today.
    NSCalendar *calendar = NSCalendar.currentCalendar;
    BOOL due = NO;
    for (WBAccount *account in [WBAccountStore shared].accounts) {
        if (!account.enabled) continue;
        NSDate *lastDate = account.lastRunAt > 0 ? [NSDate dateWithTimeIntervalSince1970:account.lastRunAt] : nil;
        if (!lastDate || ![calendar isDate:lastDate inSameDayAsDate:NSDate.date]) {
            due = YES;
            break;
        }
    }
    if (!due) {
        return NO;
    }
    [self.shared signInAllAccountsWithProgress:nil completion:^(NSInteger successCount, NSInteger failCount) {
        (void)successCount; (void)failCount;
    }];
    return YES;
}

@end
