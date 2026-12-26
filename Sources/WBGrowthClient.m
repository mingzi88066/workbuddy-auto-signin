// SPDX-License-Identifier: MIT
#import "WBGrowthClient.h"
#import "WBSigninClient.h"

static NSString *const kWBGrowthBase = @"https://copilot.tencent.com";
static NSString *const kWBWebBase = @"https://www.workbuddy.cn";

#pragma mark - JSON helpers

static id WBDig(id node, NSString *key) {
    if (![node isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *dict = (NSDictionary *)node;
    id direct = dict[key];
    if (direct != nil) return direct;
    for (NSString *wrapper in @[ @"data", @"result", @"resp", @"response" ]) {
        id nested = WBDig(dict[wrapper], key);
        if (nested != nil) return nested;
    }
    return nil;
}

static BOOL WBBool(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:NSString.class]) {
        NSString *s = [(NSString *)value lowercaseString];
        return [s isEqualToString:@"true"] || [s isEqualToString:@"1"] || [s isEqualToString:@"yes"];
    }
    return NO;
}

static NSInteger WBInt(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [(NSNumber *)value integerValue];
    if ([value isKindOfClass:NSString.class]) return [(NSString *)value integerValue];
    return 0;
}

static BOOL WBIsSuccess(NSInteger status, id json) {
    if (status < 200 || status >= 300) return NO;
    if (![json isKindOfClass:NSDictionary.class]) return NO;
    id code = ((NSDictionary *)json)[@"code"];
    if (code == nil) return YES;
    if ([code isKindOfClass:NSNumber.class]) return [(NSNumber *)code integerValue] == 0;
    if ([code isKindOfClass:NSString.class]) return [(NSString *)code integerValue] == 0;
    return NO;
}

static NSString *WBClientToken(void) {
    return [@"u-" stringByAppendingString:[NSUUID UUID].UUIDString];
}

static NSString *WBMessage(id json) {
    id msg = WBDig(json, @"msg");
    if (![msg isKindOfClass:NSString.class]) msg = WBDig(json, @"message");
    return [msg isKindOfClass:NSString.class] ? (NSString *)msg : @"";
}

static BOOL WBProgressDone(NSDictionary *task) {
    NSDictionary *progress = task[@"progress"];
    if (![progress isKindOfClass:NSDictionary.class]) return NO;
    NSInteger target = WBInt(progress[@"target"]);
    NSInteger current = WBInt(progress[@"current"]);
    return target > 0 && current >= target;
}

static NSString *WBSafeCode(id value) {
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *s = (NSString *)value;
    if (s.length == 0 || s.length > 64) return nil;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"];
    return [s rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound ? s : nil;
}

static NSDate *WBParseDate(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return nil;
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSDateFormatter new];
        fmt.dateFormat = @"yyyy-MM-dd";
        fmt.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:8 * 3600];
    });
    return [fmt dateFromString:text];
}

static NSString *WBFormatDate(NSDate *date) {
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSDateFormatter new];
        fmt.dateFormat = @"yyyy-MM-dd";
        fmt.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:8 * 3600];
    });
    return [fmt stringFromDate:date];
}

@implementation WBGrowthOptions
@end

@interface WBGrowthClient ()
@property (nonatomic, strong) NSMutableArray<NSString *> *lines;
@property (nonatomic, assign) NSInteger creditsGained;
@property (nonatomic, assign) BOOL fatal;
@property (nonatomic, strong) WBAccount *account;
@property (nonatomic, strong) WBGrowthOptions *options;
@property (nonatomic, copy) void (^progressBlock)(NSString *line);
@property (nonatomic, copy) NSDictionary *travelStatus;
@property (nonatomic, copy) NSString *travelState;
@property (nonatomic, assign) BOOL dailyLimitReached;
@end

@implementation WBGrowthClient

+ (instancetype)shared {
    static WBGrowthClient *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [WBGrowthClient new]; });
    return shared;
}

#pragma mark - HTTP

- (void)requestPath:(NSString *)path
             method:(NSString *)method
               body:(nullable NSDictionary *)body
             account:(WBAccount *)account
               base:(NSString *)base
             extra:(nullable NSDictionary<NSString *, NSString *> *)extra
        completion:(void (^)(NSInteger status, id _Nullable json))completion {
    NSURL *url = [NSURL URLWithString:[base stringByAppendingString:path]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method;
    req.timeoutInterval = 15;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSDictionary *headers = [[WBSigninClient shared] headersForAccount:account];
    for (NSString *key in headers) {
        [req setValue:headers[key] forHTTPHeaderField:key];
    }
    for (NSString *key in extra) {
        [req setValue:extra[key] forHTTPHeaderField:key];
    }
    if (body != nil) {
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil] ?: [NSData data];
    }
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            (void)error;
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            id json = nil;
            if (data.length > 0) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(status, json);
            });
        }] resume];
}

- (void)get:(NSString *)path done:(void (^)(id _Nullable json, BOOL authFail))done {
    [self get:path base:kWBGrowthBase extra:nil done:done];
}

- (void)get:(NSString *)path
       base:(NSString *)base
      extra:(nullable NSDictionary<NSString *, NSString *> *)extra
       done:(void (^)(id _Nullable json, BOOL authFail))done {
    [self requestPath:path method:@"GET" body:nil account:self.account base:base extra:extra
           completion:^(NSInteger status, id json) {
               if (status == 401) {
                   self.fatal = YES;
                   done(nil, YES);
                   return;
               }
               if (status == 403) {
                   done(nil, YES);
                   return;
               }
               done(WBIsSuccess(status, json) ? json : nil, NO);
           }];
}

- (void)post:(NSString *)path
        body:(nullable NSDictionary *)body
        done:(void (^)(id _Nullable json, NSInteger status, BOOL authFail))done {
    [self post:path body:body base:kWBGrowthBase extra:nil done:done];
}

- (void)post:(NSString *)path
        body:(nullable NSDictionary *)body
        base:(NSString *)base
       extra:(nullable NSDictionary<NSString *, NSString *> *)extra
        done:(void (^)(id _Nullable json, NSInteger status, BOOL authFail))done {
    [self requestPath:path method:@"POST" body:body account:self.account base:base extra:extra
           completion:^(NSInteger status, id json) {
               if (status == 401) {
                   self.fatal = YES;
                   done(nil, status, YES);
                   return;
               }
               if (status == 403) {
                   done(nil, status, YES);
                   return;
               }
               done(WBIsSuccess(status, json) ? json : nil, status, NO);
           }];
}

- (void)append:(NSString *)line {
    if (line.length == 0) return;
    [self.lines addObject:line];
    if (self.progressBlock) self.progressBlock(line);
}

#pragma mark - Steps

// 1. 签到（复用现有实现）
- (void)stepCheckin:(void (^)(void))done {
    [[WBSigninClient shared] signInAccount:self.account completion:^(BOOL ok, NSString *message, NSDictionary *payload) {
        (void)payload;
        [self append:[NSString stringWithFormat:@"签到：%@", message ?: (ok ? @"成功" : @"失败")]];
        done();
    }];
}

// 2. 旅行：先领已到家礼物，再在空闲且未达上限时派出
- (void)stepTravelClaim:(void (^)(void))done {
    [self get:@"/v2/activity/growth/buddy/travel/status" done:^(id json, BOOL authFail) {
        if (authFail) { [self append:@"旅行状态：登录态已失效"]; done(); return; }
        if (!json) { [self append:@"查旅行状态失败"]; done(); return; }
        NSString *state = WBDig(json, @"state");
        self.travelStatus = json;
        self.travelState = state;
        self.dailyLimitReached = WBBool(WBDig(json, @"daily_limit_reached"));
        if (![state isEqualToString:@"idle"] && ![state isEqualToString:@"traveling"] && ![state isEqualToString:@"arrived"]) {
            [self append:@"旅行状态无法识别，跳过旅行环节"];
            self.travelState = @"unknown";
            done();
            return;
        }
        if ([state isEqualToString:@"arrived"]) {
            id recordId = WBDig(json, @"record_id");
            NSDictionary *body = recordId != nil ? @{ @"record_id": recordId } : @{};
            [self post:@"/v2/activity/growth/buddy/travel/claim" body:body done:^(id cjson, NSInteger status, BOOL fail) {
                (void)status;
                if (fail) { [self append:@"领旅行礼物：登录态已失效"]; done(); return; }
                if (cjson) {
                    NSInteger got = WBInt(WBDig(cjson, @"reward_credit"));
                    self.creditsGained += got;
                    [self append:[NSString stringWithFormat:@"领旅行礼物 +%ld 积分", (long)got]];
                    self.travelState = @"idle";
                } else {
                    [self append:[NSString stringWithFormat:@"领旅行礼物失败：%@", WBMessage(json) ?: @"未知错误"]];
                }
                done();
            }];
            return;
        }
        if ([state isEqualToString:@"traveling"]) {
            [self append:@"Buddy 旅行中，暂不派出"];
        } else if (self.dailyLimitReached) {
            [self append:@"今日旅行名额已用完"];
        }
        done();
    }];
}

- (void)stepTravelDepart:(void (^)(void))done {
    if (![self.travelState isEqualToString:@"idle"] || self.dailyLimitReached) { done(); return; }
    [self get:@"/v2/activity/growth/buddy/travel/config" done:^(id json, BOOL authFail) {
        if (authFail) { done(); return; }
        if (!json) { [self append:@"查旅行配置失败"]; done(); return; }
        NSArray *locations = WBDig(json, @"locations");
        NSDictionary *first = ([locations isKindOfClass:NSArray.class] && locations.count > 0 &&
                               [locations[0] isKindOfClass:NSDictionary.class]) ? locations[0] : nil;
        id locId = first[@"id"];
        if (locId == nil) { done(); return; }
        [self post:@"/v2/activity/growth/buddy/travel/depart" body:@{ @"location_id": locId }
              done:^(id djson, NSInteger status, BOOL fail) {
                  (void)status;
                  if (fail) { done(); return; }
                  if (djson) {
                      [self append:[NSString stringWithFormat:@"派 Buddy 去%@",
                                    WBDig(djson, @"name") ?: (first[@"name"] ?: @"旅行")]];
                  } else {
                      NSString *msg = WBMessage(json);
                      if ([msg isEqualToString:@"no active buddy"]) {
                          [self append:@"派 Buddy 跳过：尚未领养 Buddy"];
                      } else {
                          [self append:[NSString stringWithFormat:@"派 Buddy 失败：%@", msg ?: @"未知错误"]];
                      }
                  }
                  done();
              }];
    }];
}

// 3. 成长任务：接受未接受任务使进度开始计，领取已完成未领奖励
- (void)stepGrowthTasks:(void (^)(void))done {
    [self get:@"/v2/activity/growth/tasks" done:^(id json, BOOL authFail) {
        if (authFail) { done(); return; }
        if (!json) { [self append:@"查成长任务失败"]; done(); return; }
        NSArray *tasks = WBDig(json, @"tasks");
        if (![tasks isKindOfClass:NSArray.class]) { done(); return; }
        NSMutableDictionary<NSString *, NSDictionary *> *titles = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *pending = [NSMutableArray array];
        NSMutableArray<NSDictionary *> *claimable = [NSMutableArray array];
        for (id item in tasks) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *task = (NSDictionary *)item;
            NSString *code = WBSafeCode(task[@"task_code"]);
            if (code.length == 0) continue;
            titles[code] = task;
            BOOL locked = WBBool(task[@"locked"]);
            NSString *accept = task[@"accept_status"];
            if (!locked && [accept isEqualToString:@"not_accepted"]) {
                [pending addObject:code];
            }
            if (!locked && ![accept isEqualToString:@"claimed"] && !WBBool(task[@"claimed"])) {
                if ([accept isEqualToString:@"completed"] || WBProgressDone(task)) {
                    [claimable addObject:task];
                }
            }
        }
        [self acceptTaskCodes:pending titles:titles completion:^{
            [self claimGrowthTasks:claimable titles:titles completion:done];
        }];
    }];
}

- (void)acceptTaskCodes:(NSArray<NSString *> *)codes
                 titles:(NSDictionary<NSString *, NSDictionary *> *)titles
             completion:(void (^)(void))completion {
    if (codes.count == 0) { completion(); return; }
    NSUInteger batchSize = 20;
    __block NSUInteger index = 0;
    __block void (^nextBatch)(void) = nil;
    nextBatch = [^{
        if (index >= codes.count) { completion(); return; }
        NSArray *batch = [codes subarrayWithRange:NSMakeRange(index, MIN(batchSize, codes.count - index))];
        index += batch.count;
        [self post:@"/v2/activity/growth/tasks/accept" body:@{ @"task_codes": batch }
              done:^(id json, NSInteger status, BOOL fail) {
                  (void)status;
                  if (fail) { completion(); return; }
                  NSArray *results = WBDig(json, @"results");
                  if ([results isKindOfClass:NSArray.class] && results.count > 0) {
                      for (id r in results) {
                          if (![r isKindOfClass:NSDictionary.class]) continue;
                          NSString *code = r[@"task_code"];
                          NSString *title = titles[code][@"title"] ?: code;
                          if ([[r[@"status"] description] isEqualToString:@"error"]) {
                              [self append:[NSString stringWithFormat:@"接任务「%@」失败：%@", title, r[@"message"] ?: @""]];
                          } else {
                              [self append:[NSString stringWithFormat:@"接任务「%@」（进度开始计）", title]];
                          }
                      }
                  } else if (json) {
                      [self append:[NSString stringWithFormat:@"接任务 %lu 项成功", (unsigned long)batch.count]];
                  } else {
                      [self append:@"接任务失败"];
                  }
                  nextBatch();
              }];
    } copy];
    if (nextBatch) nextBatch();
}

- (void)claimGrowthTasks:(NSArray<NSDictionary *> *)tasks
                  titles:(NSDictionary<NSString *, NSDictionary *> *)titles
              completion:(void (^)(void))completion {
    __block NSUInteger index = 0;
    __block void (^nextTask)(void) = nil;
    nextTask = [^{
        if (index >= tasks.count) { completion(); return; }
        NSDictionary *task = tasks[index++];
        NSString *code = WBSafeCode(task[@"task_code"]);
        if (code.length == 0) { nextTask(); return; }
        NSString *title = task[@"title"] ?: code;
        NSString *path = [NSString stringWithFormat:@"/v2/activity/growth/tasks/%@/claim", code];
        [self post:path body:@{} done:^(id json, NSInteger status, BOOL fail) {
            (void)status;
            if (fail) { completion(); return; }
            if (json) {
                NSInteger got = WBInt(WBDig(json, @"credit"));
                if (got == 0) got = WBInt(task[@"reward_credit"]);
                self.creditsGained += got;
                [self append:[NSString stringWithFormat:@"领任务奖「%@」+%ld 积分", title, (long)got]];
            } else {
                [self append:[NSString stringWithFormat:@"领任务奖「%@」失败", title]];
            }
            nextTask();
        }];
    } copy];
    if (nextTask) nextTask();
}

// 4. 等级任务领奖（无 /v2 前缀）
- (void)stepLevelTasks:(void (^)(void))done {
    [self get:@"/activity/growth/tasks" done:^(id json, BOOL authFail) {
        if (authFail || !json) { done(); return; }
        NSArray *tasks = WBDig(json, @"tasks");
        if (![tasks isKindOfClass:NSArray.class]) { done(); return; }
        NSMutableArray<NSDictionary *> *claimable = [NSMutableArray array];
        for (id item in tasks) {
            if (![item isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *task = (NSDictionary *)item;
            NSString *code = WBSafeCode(task[@"code"] ?: task[@"task_code"]);
            if (code.length == 0 || WBBool(task[@"locked"]) || WBBool(task[@"claimed"])) continue;
            NSString *statusText = [[task[@"status"] ?: task[@"accept_status"] description] lowercaseString];
            if ([statusText isEqualToString:@"claimed"] || [statusText isEqualToString:@"locked"]) continue;
            if ([statusText isEqualToString:@"completed"] || WBProgressDone(task)) {
                [claimable addObject:task];
            }
        }
        __block NSUInteger index = 0;
        __block void (^nextTask)(void) = nil;
        nextTask = [^{
            if (index >= claimable.count) { done(); return; }
            NSDictionary *task = claimable[index++];
            NSString *code = WBSafeCode(task[@"code"] ?: task[@"task_code"]);
            NSString *path = [NSString stringWithFormat:@"/activity/growth/tasks/%@/claim", code];
            [self post:path body:@{} done:^(id cjson, NSInteger status, BOOL fail) {
                (void)status;
                if (fail) { done(); return; }
                if (cjson) {
                    NSInteger got = WBInt(WBDig(cjson, @"credit"));
                    if (got == 0) got = WBInt(task[@"reward_credit"]);
                    self.creditsGained += got;
                    [self append:[NSString stringWithFormat:@"领等级任务「%@」+%ld 积分", task[@"title"] ?: code, (long)got]];
                }
                nextTask();
            }];
        } copy];
        if (nextTask) nextTask();
    }];
}

// 5. 礼包与一次性补偿
- (void)stepGifts:(void (^)(void))done {
    NSArray<NSArray<NSString *> *> *items = @[
        @[ @"新手礼包", @"/billing/meter/check-gift-claimed", @"/billing/meter/claim-gift" ],
        @[ @"补偿积分", @"/billing/meter/compensation-status", @"/billing/meter/claim-compensation" ]
    ];
    __block NSUInteger index = 0;
    __block void (^nextGift)(void) = nil;
    nextGift = [^{
        if (index >= items.count) { done(); return; }
        NSArray<NSString *> *item = items[index++];
        [self post:item[1] body:@{} done:^(id json, NSInteger status, BOOL fail) {
            (void)status;
            if (fail || !json) { nextGift(); return; }
            if (WBBool(WBDig(json, @"active")) && !WBBool(WBDig(json, @"claimed")) &&
                WBInt(WBDig(json, @"credit_num")) > 0) {
                [self post:item[2] body:@{} done:^(id cjson, NSInteger cstatus, BOOL cfail) {
                    (void)cstatus;
                    if (!cfail && cjson) {
                        NSInteger got = WBInt(WBDig(cjson, @"credit"));
                        if (got == 0) got = WBInt(WBDig(json, @"credit_num"));
                        self.creditsGained += got;
                        [self append:[NSString stringWithFormat:@"领%@ +%ld 积分", item[0], (long)got]];
                    }
                    nextGift();
                }];
            } else {
                nextGift();
            }
        }];
    } copy];
    if (nextGift) nextGift();
}

// 6. 活动页任务领奖（仅领取已完成未入账的任务）
- (void)stepCampaignTasks:(void (^)(void))done {
    NSMutableArray<NSString *> *codes = [NSMutableArray arrayWithObject:@"campaign_reporter_2026"];
    NSDictionary *extra = @{ @"X-Client-Platform": @"miniprogram" };
    [self get:@"/v2/activity/workbuddy/banner" done:^(id banner, BOOL authFail) {
        if (authFail) { done(); return; }
        if (banner) {
            NSString *activityId = WBDig(banner, @"activity_id");
            NSString *code = WBSafeCode(activityId);
            if (code && ![codes containsObject:code]) [codes addObject:code];
            NSDictionary *action = WBDig(banner, @"action");
            for (NSString *key in @[ @"url", @"fallback_url" ]) {
                NSString *link = action[key];
                NSURLComponents *comp = link ? [NSURLComponents componentsWithString:link] : nil;
                for (NSURLQueryItem *q in comp.queryItems) {
                    if ([q.name isEqualToString:@"activity_code"]) {
                        NSString *c = WBSafeCode(q.value);
                        if (c && ![codes containsObject:c]) [codes addObject:c];
                    }
                }
            }
        }
        __block NSUInteger index = 0;
        __block void (^nextCamp)(void) = nil;
        nextCamp = [^{
            if (index >= codes.count) { done(); return; }
            NSString *camp = codes[index++];
            NSString *path = [NSString stringWithFormat:@"/portal/activity/tasks?activity_code=%@", camp];
            [self get:path base:kWBGrowthBase extra:extra done:^(id json, BOOL fail) {
                if (fail || !json) { nextCamp(); return; }
                NSArray *tasks = WBDig(json, @"tasks");
                NSArray *progress = WBDig(json, @"progress");
                if (![tasks isKindOfClass:NSArray.class]) { nextCamp(); return; }
                NSMutableDictionary<NSString *, NSDictionary *> *progMap = [NSMutableDictionary dictionary];
                for (id p in progress) {
                    if ([p isKindOfClass:NSDictionary.class] && p[@"task_code"]) progMap[p[@"task_code"]] = p;
                }
                __block NSUInteger ti = 0;
                __block void (^nextTask)(void) = nil;
                nextTask = [^{
                    if (ti >= tasks.count) { nextCamp(); return; }
                    NSDictionary *task = tasks[ti++];
                    if (![task isKindOfClass:NSDictionary.class] || !WBBool(task[@"enabled"] ?: @YES)) {
                        nextTask(); return;
                    }
                    NSString *tcode = WBSafeCode(task[@"task_code"]);
                    if (tcode.length == 0) { nextTask(); return; }
                    NSDictionary *prow = progMap[tcode] ?: @{};
                    if (prow[@"claimed_at"]) { nextTask(); return; }
                    NSInteger target = WBInt(task[@"target_count"]);
                    NSInteger cur = WBInt(prow[@"progress"]);
                    if (prow[@"completed_at"] || (target > 0 && cur >= target)) {
                        NSString *cpath = [NSString stringWithFormat:@"/portal/activity/tasks/%@/claim?activity_code=%@", tcode, camp];
                        [self post:cpath body:@{} base:kWBGrowthBase extra:extra done:^(id cjson, NSInteger status, BOOL cfail) {
                            (void)status;
                            if (!cfail && cjson) {
                                NSInteger got = WBInt(WBDig(cjson, @"credit"));
                                if (got == 0) got = WBInt(task[@"reward_credit"]);
                                self.creditsGained += got;
                                [self append:[NSString stringWithFormat:@"领活动「%@」+%ld 积分", task[@"title"] ?: tcode, (long)got]];
                            }
                            nextTask();
                        }];
                    } else {
                        nextTask();
                    }
                } copy];
                if (nextTask) nextTask();
            }];
        } copy];
        if (nextCamp) nextCamp();
    }];
}

// 7. 连登奖励兑换
- (void)stepRedeem:(void (^)(void))done {
    [self get:@"/v2/activity/growth/redeem/summary" done:^(id json, BOOL authFail) {
        if (authFail || !json) { done(); return; }
        NSArray<NSArray *> *tiers = @[
            @[ @"7d", @"starter", @"入门" ],
            @[ @"14d", @"advanced", @"进阶" ],
            @[ @"28d", @"legendary", @"巅峰" ]
        ];
        __block NSUInteger index = 0;
        __block void (^nextTier)(void) = nil;
        nextTier = [^{
            if (index >= tiers.count) { done(); return; }
            NSArray *tier = tiers[index++];
            NSString *status = WBDig(json, [NSString stringWithFormat:@"%@_status", tier[1]]);
            if (status.length == 0 || [status isEqualToString:@"claimed"] || [status isEqualToString:@"locked"]) {
                nextTier(); return;
            }
            [self post:@"/v2/activity/growth/redeem"
                  body:@{ @"tier": tier[0], @"client_token": WBClientToken() }
                  done:^(id cjson, NSInteger statusCode, BOOL fail) {
                      if (!fail && cjson) {
                          NSInteger got = WBInt(WBDig(cjson, @"credit_granted"));
                          self.creditsGained += got;
                          [self append:[NSString stringWithFormat:@"连登兑换「%@」成功%@", tier[2],
                                        got > 0 ? [NSString stringWithFormat:@" +%ld 积分", (long)got] : @""]];
                      } else if (statusCode == 403 && [WBMessage(cjson) containsString:@"不足"]) {
                          [self append:[NSString stringWithFormat:@"连登兑换「%@」未解锁", tier[2]]];
                      } else if (statusCode != 403) {
                          [self append:[NSString stringWithFormat:@"连登兑换「%@」失败：%@", tier[2], WBMessage(cjson) ?: @"未知错误"]];
                      }
                      nextTier();
                  }];
        } copy];
        if (nextTier) nextTier();
    }];
}

// 8a. 补登卡（消耗类）
- (void)stepMakeup:(void (^)(void))done {
    [self get:@"/v2/activity/growth/streak" done:^(id streakJson, BOOL authFail) {
        if (authFail || !streakJson) { done(); return; }
        NSInteger cards = 0;
        id cardsObj = WBDig(streakJson, @"makeup_cards");
        if ([cardsObj isKindOfClass:NSDictionary.class]) cards = WBInt(((NSDictionary *)cardsObj)[@"balance"]);
        else cards = WBInt(cardsObj);
        if (cards <= 0) { done(); return; }
        [self get:@"/v2/activity/growth/heatmap" done:^(id heatJson, BOOL fail) {
            if (fail || !heatJson) { done(); return; }
            NSDictionary *todayObj = WBDig(heatJson, @"today");
            NSDate *today = WBParseDate(todayObj[@"date"]);
            NSDate *launch = WBParseDate(WBDig(streakJson, @"launch_date"));
            NSDate *floor = WBParseDate(@"2026-06-17");
            if (!today) { done(); return; }
            NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
            cal.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:8 * 3600];
            NSDateComponents *comp = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:today];
            comp.day = 1;
            NSDate *monthStart = [cal dateFromComponents:comp];
            NSDate *start = launch ? [launch laterDate:monthStart] : monthStart;
            if (floor) start = [start laterDate:floor];
            NSArray *madeUp = WBDig(streakJson, @"makeup_dates");
            NSMutableSet<NSString *> *madeUpSet = [NSMutableSet set];
            for (id d in madeUp) if ([d isKindOfClass:NSString.class]) [madeUpSet addObject:d];
            NSArray *cells = WBDig(heatJson, @"cells");
            NSMutableArray<NSString *> *candidates = [NSMutableArray array];
            for (id cell in cells) {
                if (![cell isKindOfClass:NSDictionary.class]) continue;
                NSDate *day = WBParseDate(cell[@"date"]);
                if (!day || [day compare:start] == NSOrderedAscending) continue;
                if ([day compare:today] != NSOrderedAscending) continue;
                if (WBInt(cell[@"score"]) != 0) continue;
                NSString *ds = cell[@"date"];
                if ([madeUpSet containsObject:ds]) continue;
                [candidates addObject:ds];
            }
            [candidates sortUsingSelector:@selector(compare:)];
            if (candidates.count == 0) { done(); return; }
            NSString *target = candidates.lastObject;
            [self post:@"/v2/activity/growth/makeup-cards/use" body:@{ @"target_date": target }
                  done:^(id cjson, NSInteger status, BOOL cfail) {
                      if (!cfail && cjson) {
                          [self append:[NSString stringWithFormat:@"补登 %@", target]];
                      } else if (status != 400) {
                          [self append:[NSString stringWithFormat:@"补登 %@ 失败：%@", target, WBMessage(cjson) ?: @"未知错误"]];
                      }
                      done();
                  }];
        }];
    }];
}

// 8b. 盲盒抽奖（消耗类，每轮最多 1 次）
- (void)stepLottery:(void (^)(void))done {
    [self get:@"/v2/activity/growth/lottery/chances" done:^(id json, BOOL authFail) {
        if (authFail || !json) { done(); return; }
        if (WBInt(WBDig(json, @"balance")) <= 0) { done(); return; }
        [self post:@"/v2/activity/growth/lottery/draw" body:@{ @"client_token": WBClientToken() }
              done:^(id djson, NSInteger status, BOOL fail) {
                  (void)status;
                  if (!fail && djson) {
                      id prize = WBDig(djson, @"prize_name") ?: WBDig(djson, @"prize");
                      [self append:[NSString stringWithFormat:@"抽奖获得：%@", prize ?: @"未知"]];
                  } else if (status != 403) {
                      [self append:[NSString stringWithFormat:@"抽奖失败：%@", WBMessage(djson) ?: @"未知错误"]];
                  }
                  done();
              }];
    }];
}

// 8c. Buddy 盲盒（消耗能量，每轮最多 1 次）
- (void)stepBuddyBox:(void (^)(void))done {
    if (![self.travelState isEqualToString:@"idle"]) { done(); return; }
    [self get:@"/v2/activity/growth/buddy/quota" done:^(id json, BOOL authFail) {
        if (authFail || !json) { done(); return; }
        NSInteger affordable = WBInt(WBDig(json, @"affordable"));
        NSInteger maxOpen = WBInt(WBDig(json, @"max_open_count"));
        if (affordable <= 0) { done(); return; }
        NSInteger count = MIN(affordable, maxOpen > 0 ? maxOpen : 1);
        [self post:@"/v2/activity/growth/buddy/open"
              body:@{ @"count": @(count), @"client_token": WBClientToken() }
              done:^(id ojson, NSInteger status, BOOL fail) {
                  (void)status;
                  if (!fail && ojson) {
                      [self append:[NSString stringWithFormat:@"开 Buddy 盲盒 ×%ld", (long)count]];
                  } else {
                      [self append:[NSString stringWithFormat:@"开 Buddy 盲盒失败：%@", WBMessage(ojson) ?: @"未知错误"]];
                  }
                  done();
              }];
    }];
}

// 9. 展示状态：能量、连签天数、余额
- (void)stepSummary:(void (^)(void))done {
    [self get:@"/v2/activity/growth/energy" done:^(id energyJson, BOOL authFail) {
        if (authFail) { done(); return; }
        [self get:@"/v2/activity/growth/streak" done:^(id streakJson, BOOL fail) {
            if (fail) { done(); return; }
            NSInteger energy = WBInt(WBDig(energyJson, @"balance"));
            NSInteger days = WBInt(WBDig(WBDig(streakJson, @"streak"), @"days"));
            [self post:@"/billing/meter/get-user-resource-summary"
                  body:@{}
                  base:kWBWebBase
                 extra:@{ @"X-Client-Platform": @"workbuddy", @"Language": @"zh-CN" }
                  done:^(id balanceJson, NSInteger status, BOOL bfail) {
                      (void)status;
                      (void)bfail;
                      NSInteger balance = WBInt(WBDig(balanceJson, @"TotalCredits"));
                      NSMutableArray<NSString *> *tail = [NSMutableArray array];
                      if (energy > 0) [tail addObject:[NSString stringWithFormat:@"能量 %ld", (long)energy]];
                      if (days > 0) [tail addObject:[NSString stringWithFormat:@"连签 %ld 天", (long)days]];
                      if (balance > 0) [tail addObject:[NSString stringWithFormat:@"余额 %ld 积分", (long)balance]];
                      if (self.creditsGained > 0) [tail addObject:[NSString stringWithFormat:@"本次 +%ld 积分", (long)self.creditsGained]];
                      if (tail.count > 0) [self append:[NSString stringWithFormat:@"（%@）", [tail componentsJoinedByString:@"，"]]];
                      done();
                  }];
        }];
    }];
}

#pragma mark - Runner

- (void)completeDailyTasksForAccount:(WBAccount *)account
                             options:(WBGrowthOptions *)options
                            progress:(nullable void (^)(NSString *line))progress
                          completion:(void (^)(BOOL ok, NSString *summary, NSInteger creditsGained))completion {
    if (account.accessToken.length == 0) {
        completion(NO, @"缺少登录凭据，请重新登录", 0);
        return;
    }
    self.account = account;
    self.options = options ?: [WBGrowthOptions new];
    self.progressBlock = progress;
    self.lines = [NSMutableArray array];
    self.creditsGained = 0;
    self.fatal = NO;
    self.travelStatus = nil;
    self.travelState = nil;
    self.dailyLimitReached = NO;

    NSMutableArray<void (^)(void (^)(void))> *steps = [NSMutableArray array];
    [steps addObject:^(void (^done)(void)) { [self stepCheckin:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepTravelClaim:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepTravelDepart:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepGrowthTasks:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepLevelTasks:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepGifts:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepCampaignTasks:done]; }];
    [steps addObject:^(void (^done)(void)) { [self stepRedeem:done]; }];
    if (self.options.includeConsumables) {
        [steps addObject:^(void (^done)(void)) { [self stepMakeup:done]; }];
        [steps addObject:^(void (^done)(void)) { [self stepLottery:done]; }];
        [steps addObject:^(void (^done)(void)) { [self stepBuddyBox:done]; }];
    }
    [steps addObject:^(void (^done)(void)) { [self stepSummary:done]; }];

    __block void (^runStep)(NSUInteger) = nil;
    runStep = ^(NSUInteger idx) {
        if (self.fatal || idx >= steps.count) {
            // 不能在正在执行的 block 内把持有它的 __block 变量置 nil：
            // 那会立即释放当前 block 及其捕获的 completion / steps，导致 SIGSEGV。
            NSString *summary = self.lines.count > 0 ? [self.lines componentsJoinedByString:@"；"] : @"无可领取项";
            if (self.fatal) summary = [summary stringByAppendingString:@"（登录态失效，请重新登录）"];
            BOOL ok = !self.fatal;
            NSInteger gained = self.creditsGained;
            self.account = nil;
            self.options = nil;
            self.progressBlock = nil;
            completion(ok, summary, gained);
            return;
        }
        steps[idx](^{
            runStep(idx + 1);
        });
    };
    runStep(0);
}

- (void)completeDailyTasksForAllAccountsWithOptions:(WBGrowthOptions *)options
                                           progress:(nullable void (^)(WBAccount *account, NSString *line))progress
                                         completion:(void (^)(NSInteger successCount, NSInteger failCount, NSInteger totalCredits))completion {
    NSMutableArray<WBAccount *> *accounts = [NSMutableArray array];
    for (WBAccount *account in [WBAccountStore shared].accounts) {
        if (account.enabled) [accounts addObject:account];
    }
    __block NSUInteger index = 0;
    __block NSInteger success = 0, fail = 0, total = 0;
    __block void (^next)(void) = nil;
    next = ^{
        if (index >= accounts.count) {
            // 同上：不要在自身 block 内释放 next，否则 completion 等捕获变量会失效。
            if (completion) completion(success, fail, total);
            return;
        }
        WBAccount *account = accounts[index++];
        [self completeDailyTasksForAccount:account options:options
                                  progress:progress ? ^(NSString *line) { progress(account, line); } : nil
                                completion:^(BOOL ok, NSString *summary, NSInteger creditsGained) {
                                    (void)summary;
                                    if (ok) success++; else fail++;
                                    total += creditsGained;
                                    if (next) next();
                                }];
    };
    if (next) next();
}

@end
