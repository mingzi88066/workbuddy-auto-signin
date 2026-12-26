// SPDX-License-Identifier: MIT
#import "RootViewController.h"
#import <os/log.h>
#import "WBAccountStore.h"
#import "WBSigninClient.h"
#import "WBGrowthClient.h"

static os_log_t WBRootLog(void) { static os_log_t log; static dispatch_once_t once; dispatch_once(&once, ^{ log = os_log_create("local.apelin.workbuddyautosignin", "root"); }); return log; }

@interface WBAccountCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@end
@implementation WBAccountCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        _titleLabel = [UILabel new];
        _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _titleLabel.numberOfLines = 0;
        _detailLabel = [UILabel new];
        _detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _detailLabel.textColor = UIColor.secondaryLabelColor;
        _detailLabel.numberOfLines = 0;
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ _titleLabel, _detailLabel ]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 4;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10],
            [stack.leadingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.leadingAnchor],
            [stack.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor],
        ]];
    }
    return self;
}
@end

@interface RootViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UITextField *phoneField;
@property (nonatomic, strong) UITextField *codeField;
@property (nonatomic, strong) UIButton *sendCodeButton;
@property (nonatomic, strong) UIButton *loginButton;
@property (nonatomic, strong) UILabel *loginStatusLabel;
@property (nonatomic, strong) UISwitch *autoSwitch;
@property (nonatomic, strong) UISwitch *includeConsumablesSwitch;
@property (nonatomic, strong) UIButton *runDailyButton;
@property (nonatomic, strong) UIButton *signAllButton;
@property (nonatomic, strong) UIButton *refreshCreditButton;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) NSMutableArray<WBAccount *> *accounts;
@property (nonatomic, copy) NSString *lastLogText;
@end

@implementation RootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    os_log(WBRootLog(), "viewDidLoad begin");
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = @"WorkBuddy 签到";
    _accounts = [NSMutableArray arrayWithArray:[WBAccountStore shared].accounts];
    os_log(WBRootLog(), "viewDidLoad accounts=%lu", (unsigned long)_accounts.count);
    [self log:@"[WBACCT] %@", [[WBAccountStore shared] debugSummary]];
    [self buildUI];
    os_log(WBRootLog(), "viewDidLoad buildUI done");
    [self reloadAccounts];
    [self checkAutoSignIn];
    os_log(WBRootLog(), "viewDidLoad end");
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    os_log(WBRootLog(), "viewWillAppear");
    [self reloadAccounts];
}

#pragma mark - UI

- (void)buildUI {
    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];
    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    UIStackView *content = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 10;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scrollView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:12],
        [content.leadingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.trailingAnchor constant:-16],
        [content.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor constant:-24],
        [content.widthAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.widthAnchor constant:-32],
    ]];

    [content addArrangedSubview:[self sectionTitle:@"登录 WorkBuddy（手机号 + 验证码）"]];

    self.phoneField = [self textFieldWithPlaceholder:@"手机号"];
    self.phoneField.keyboardType = UIKeyboardTypePhonePad;
    self.phoneField.delegate = self;
    [content addArrangedSubview:self.phoneField];

    UIStackView *codeRow = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    codeRow.axis = UILayoutConstraintAxisHorizontal;
    codeRow.spacing = 8;
    self.codeField = [self textFieldWithPlaceholder:@"短信验证码"];
    self.codeField.keyboardType = UIKeyboardTypeNumberPad;
    self.codeField.delegate = self;
    self.sendCodeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.sendCodeButton setTitle:@"获取验证码" forState:UIControlStateNormal];
    self.sendCodeButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCallout];
    [self.sendCodeButton addTarget:self action:@selector(sendCodeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.sendCodeButton addTarget:self action:@selector(buttonTouchDown:) forControlEvents:UIControlEventTouchDown];
    [self.sendCodeButton addTarget:self action:@selector(buttonTouchUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [codeRow addArrangedSubview:self.codeField];
    [codeRow addArrangedSubview:self.sendCodeButton];
    [content addArrangedSubview:codeRow];

    self.loginButton = [self primaryButtonWithTitle:@"登录" action:@selector(loginTapped)];
    [content addArrangedSubview:self.loginButton];

    self.loginStatusLabel = [UILabel new];
    self.loginStatusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.loginStatusLabel.textColor = UIColor.secondaryLabelColor;
    self.loginStatusLabel.numberOfLines = 0;
    self.loginStatusLabel.text = @"用手机号和验证码登录，成功后保存账号；支持多账号，可对每个账号单独签到。";
    [content addArrangedSubview:self.loginStatusLabel];
    [content setCustomSpacing:20 afterView:self.loginStatusLabel];

    [content addArrangedSubview:[self sectionTitle:@"账号与签到"]];

    UIStackView *autoRow = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    autoRow.axis = UILayoutConstraintAxisHorizontal;
    autoRow.spacing = 8;
    UILabel *autoLabel = [UILabel new];
    autoLabel.text = @"每天自动签到（打开 App 时检查）";
    autoLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    autoLabel.numberOfLines = 0;
    self.autoSwitch = [UISwitch new];
    self.autoSwitch.on = [[NSUserDefaults standardUserDefaults] boolForKey:@"WB_AUTO_SIGNIN"];
    [self.autoSwitch addTarget:self action:@selector(autoSwitchChanged) forControlEvents:UIControlEventValueChanged];
    [autoRow addArrangedSubview:autoLabel];
    [autoRow addArrangedSubview:self.autoSwitch];
    [autoRow setDistribution:UIStackViewDistributionEqualSpacing];
    [content addArrangedSubview:autoRow];

    [content addArrangedSubview:[self sectionTitle:@"每日一键任务"]];

    UIStackView *consumableRow = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    consumableRow.axis = UILayoutConstraintAxisHorizontal;
    consumableRow.spacing = 8;
    UILabel *consumableLabel = [UILabel new];
    consumableLabel.text = @"含消耗项（补登卡 / 抽奖 / Buddy 盲盒）";
    consumableLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    consumableLabel.textColor = UIColor.secondaryLabelColor;
    consumableLabel.numberOfLines = 0;
    self.includeConsumablesSwitch = [UISwitch new];
    self.includeConsumablesSwitch.on = [[NSUserDefaults standardUserDefaults] boolForKey:@"WB_INCLUDE_CONSUMABLES"];
    [self.includeConsumablesSwitch addTarget:self action:@selector(consumablesSwitchChanged) forControlEvents:UIControlEventValueChanged];
    [consumableRow addArrangedSubview:consumableLabel];
    [consumableRow addArrangedSubview:self.includeConsumablesSwitch];
    [consumableRow setDistribution:UIStackViewDistributionEqualSpacing];
    [content addArrangedSubview:consumableRow];

    self.runDailyButton = [self primaryButtonWithTitle:@"一键完成每日任务（全部账号）" action:@selector(runDailyTapped)];
    [content addArrangedSubview:self.runDailyButton];

    UILabel *dailyHint = [UILabel new];
    dailyHint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    dailyHint.textColor = UIColor.secondaryLabelColor;
    dailyHint.numberOfLines = 0;
    dailyHint.text = @"涵盖签到、领旅行礼物/派 Buddy、接任务并领奖、等级任务、礼包补偿、活动任务与连登兑换；默认不消耗能量或补登卡。";
    [content addArrangedSubview:dailyHint];
    [content setCustomSpacing:20 afterView:dailyHint];

    self.signAllButton = [self primaryButtonWithTitle:@"立即签到全部账号" action:@selector(signAllTapped)];
    [content addArrangedSubview:self.signAllButton];

    self.refreshCreditButton = [self primaryButtonWithTitle:@"查询剩余积分" action:@selector(refreshCreditTapped)];
    [content addArrangedSubview:self.refreshCreditButton];

    self.statusLabel = [UILabel new];
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.statusLabel.textColor = UIColor.secondaryLabelColor;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @"";
    [content addArrangedSubview:self.statusLabel];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 0, 0) style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.tableView registerClass:WBAccountCell.class forCellReuseIdentifier:@"AccountCell"];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 70;
    [content addArrangedSubview:self.tableView];

    [content addArrangedSubview:[self sectionTitle:@"运行日志"]];
    self.logView = [UITextView new];
    self.logView.editable = NO;
    self.logView.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    self.logView.textColor = UIColor.secondaryLabelColor;
    self.logView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.logView.layer.cornerRadius = 8;
    self.logView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.logView.heightAnchor constraintEqualToConstant:180].active = YES;
    [content addArrangedSubview:self.logView];
    self.logView.text = self.lastLogText ?: @"暂无日志";

    // Keep table height dynamic once loaded
    [self.tableView.heightAnchor constraintEqualToConstant:220].active = YES;
}

- (UILabel *)sectionTitle:(NSString *)text {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    label.numberOfLines = 0;
    return label;
}

- (UITextField *)textFieldWithPlaceholder:(NSString *)placeholder {
    UITextField *field = [UITextField new];
    field.placeholder = placeholder;
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    [field.heightAnchor constraintEqualToConstant:44].active = YES;
    return field;
}

- (UIButton *)primaryButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    button.backgroundColor = UIColor.systemBlueColor;
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.layer.cornerRadius = 10;
    [button.heightAnchor constraintEqualToConstant:46].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button addTarget:self action:@selector(buttonTouchDown:) forControlEvents:UIControlEventTouchDown];
    [button addTarget:self action:@selector(buttonTouchUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    return button;
}

- (void)buttonTouchDown:(UIButton *)sender {
    sender.alpha = 0.6;
}

- (void)buttonTouchUp:(UIButton *)sender {
    sender.alpha = 1.0;
}

- (void)log:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[%@] %@", [self timeString], message];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *combined = self.logView.text.length > 0 && ![self.logView.text isEqualToString:@"暂无日志"]
            ? [NSString stringWithFormat:@"%@\n%@", self.logView.text, line]
            : line;
        // keep last 200 lines
        NSArray<NSString *> *lines = [combined componentsSeparatedByString:@"\n"];
        if (lines.count > 200) {
            combined = [[lines subarrayWithRange:NSMakeRange(lines.count - 200, 200)] componentsJoinedByString:@"\n"];
        }
        self.logView.text = combined;
        self.lastLogText = combined;
        [self.logView scrollRangeToVisible:NSMakeRange(self.logView.text.length, 0)];
    });
}

- (NSString *)timeString {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.dateFormat = @"HH:mm:ss";
    });
    return [formatter stringFromDate:NSDate.date];
}

#pragma mark - Login actions

- (void)sendCodeTapped {
    [self.view endEditing:YES];
    NSString *phone = self.phoneField.text ?: @"";
    if (phone.length == 0) {
        self.loginStatusLabel.text = @"请输入手机号";
        return;
    }
    self.sendCodeButton.enabled = NO;
    self.loginStatusLabel.text = @"正在发送验证码…";
    __weak typeof(self) weakSelf = self;
    [[WBSigninClient shared] sendSMSCodeForPhone:phone completion:^(BOOL ok, NSString *message, NSDictionary *payload) {
        (void)ok; (void)payload;
        weakSelf.sendCodeButton.enabled = YES;
        weakSelf.loginStatusLabel.text = message;
        [weakSelf log:@"发送验证码：%@", message];
    }];
}

- (void)loginTapped {
    [self.view endEditing:YES];
    NSString *phone = self.phoneField.text ?: @"";
    NSString *code = self.codeField.text ?: @"";
    self.loginButton.enabled = NO;
    self.loginStatusLabel.text = @"正在登录…";
    __weak typeof(self) weakSelf = self;
    [[WBSigninClient shared] loginWithPhone:phone code:code completion:^(BOOL ok, WBAccount *account, NSString *message) {
        weakSelf.loginButton.enabled = YES;
        if (ok) {
            weakSelf.loginStatusLabel.text = message;
            [weakSelf log:@"登录成功：%@ (%@)", account.nickname, account.phone];
            weakSelf.codeField.text = @"";
            [weakSelf reloadAccounts];
        } else {
            weakSelf.loginStatusLabel.text = message;
            [weakSelf log:@"登录失败：%@", message];
        }
    }];
}

- (void)autoSwitchChanged {
    [[NSUserDefaults standardUserDefaults] setBool:self.autoSwitch.isOn forKey:@"WB_AUTO_SIGNIN"];
    [self checkAutoSignIn];
}

- (void)checkAutoSignIn {
    if (!self.autoSwitch.isOn) {
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if ([WBSigninClient signInAllAccountsIfDue]) {
            [self log:@"已触发每日自动签到"];
        }
    });
}

- (void)signAllTapped {
    os_log(WBRootLog(), "signAllTapped start accounts=%lu", (unsigned long)self.accounts.count);
    if (self.accounts.count == 0) {
        self.statusLabel.text = @"暂无账号，请先登录";
        return;
    }
    // Enabled accounts count: WBSigninClient filters by account.enabled.
    NSUInteger enabled = 0;
    for (WBAccount *a in self.accounts) { if (a.enabled) enabled++; }
    if (enabled == 0) {
        self.statusLabel.text = @"暂无已启用的账号";
        return;
    }
    self.signAllButton.enabled = NO;
    self.statusLabel.text = @"正在签到…";
    __weak typeof(self) weakSelf = self;
    [[WBSigninClient shared] signInAllAccountsWithProgress:^(WBAccount *account, BOOL ok, NSString *message) {
        os_log(WBRootLog(), "signAll progress ok=%d phone=%{public}@ msg=%{public}@", ok, account.phone, message);
        [weakSelf log:@"%@ (%@)：%@", account.nickname, account.phone, message];
    } completion:^(NSInteger successCount, NSInteger failCount) {
        os_log(WBRootLog(), "signAll completion success=%ld fail=%ld", (long)successCount, (long)failCount);
        weakSelf.signAllButton.enabled = YES;
        weakSelf.statusLabel.text = [NSString stringWithFormat:@"签到完成：成功 %ld，失败 %ld", (long)successCount, (long)failCount];
        [weakSelf reloadAccounts];
    }];
}

- (WBGrowthOptions *)currentGrowthOptions {
    WBGrowthOptions *options = [WBGrowthOptions new];
    options.includeConsumables = self.includeConsumablesSwitch.isOn;
    return options;
}

- (void)consumablesSwitchChanged {
    [[NSUserDefaults standardUserDefaults] setBool:self.includeConsumablesSwitch.isOn forKey:@"WB_INCLUDE_CONSUMABLES"];
}

- (void)runDailyTapped {
    NSUInteger enabled = 0;
    for (WBAccount *a in self.accounts) { if (a.enabled) enabled++; }
    if (enabled == 0) {
        self.statusLabel.text = @"暂无已启用的账号";
        return;
    }
    self.runDailyButton.enabled = NO;
    self.statusLabel.text = @"正在执行每日一键任务…";
    [self log:@"开始每日一键任务，账号数=%lu，消耗项=%@", (unsigned long)enabled, self.includeConsumablesSwitch.isOn ? @"开" : @"关"];
    __weak typeof(self) weakSelf = self;
    [[WBGrowthClient shared] completeDailyTasksForAllAccountsWithOptions:[self currentGrowthOptions]
        progress:^(WBAccount *account, NSString *line) {
            [weakSelf log:@"%@ (%@)：%@", account.nickname, account.phone, line];
        }
        completion:^(NSInteger successCount, NSInteger failCount, NSInteger totalCredits) {
            weakSelf.runDailyButton.enabled = YES;
            NSString *status = [NSString stringWithFormat:@"每日任务完成：成功 %ld，失败 %ld，共获得 %ld 积分",
                                (long)successCount, (long)failCount, (long)totalCredits];
            weakSelf.statusLabel.text = status;
            [weakSelf log:@"%@", status];
            [weakSelf reloadAccounts];
        }];
}

- (void)runDailyForAccount:(WBAccount *)account {
    self.runDailyButton.enabled = NO;
    self.statusLabel.text = [NSString stringWithFormat:@"正在执行「%@」每日任务…", account.nickname];
    __weak typeof(self) weakSelf = self;
    [[WBGrowthClient shared] completeDailyTasksForAccount:account
        options:[self currentGrowthOptions]
        progress:^(NSString *line) {
            [weakSelf log:@"%@ (%@)：%@", account.nickname, account.phone, line];
        }
        completion:^(BOOL ok, NSString *summary, NSInteger creditsGained) {
            weakSelf.runDailyButton.enabled = YES;
            weakSelf.statusLabel.text = [NSString stringWithFormat:@"%@：%@（+%ld 积分）",
                                         ok ? @"完成" : @"失败", summary, (long)creditsGained];
            [weakSelf log:@"%@", weakSelf.statusLabel.text];
            [weakSelf reloadAccounts];
        }];
}

#pragma mark - Account list

- (void)refreshCreditTapped {
    if (self.accounts.count == 0) {
        self.statusLabel.text = @"暂无账号，请先登录";
        return;
    }
    self.refreshCreditButton.enabled = NO;
    self.statusLabel.text = @"正在查询剩余积分…";
    [self log:@"开始查询剩余积分，账号数=%lu", (unsigned long)self.accounts.count];
    __weak typeof(self) weakSelf = self;
    __block NSInteger remaining = self.accounts.count;
    __block NSInteger okCount = 0;
    __block NSInteger totalBalance = 0;
    __block NSString *lastError = nil;
    for (WBAccount *account in self.accounts) {
        // 用 accountId 作为回写键：接口回调里持有的账号对象可能已不是当前列表里的实例。
        NSString *accountId = [account.accountId copy];
        [[WBSigninClient shared] fetchCreditBalanceWithAccount:account completion:^(BOOL ok, NSInteger balance, NSString *message) {
            if (ok) {
                okCount++;
                totalBalance += balance;
                [[WBAccountStore shared] addOrUpdateAccount:account];
                [weakSelf log:@"%@ (%@)：%@", account.nickname, account.phone, message];
            } else if (message.length > 0) {
                lastError = message;
                [weakSelf log:@"%@ (%@)：%@", account.nickname, account.phone, message];
            }
            remaining--;
            if (remaining <= 0) {
                NSString *status = [NSString stringWithFormat:@"积分查询完成：成功 %ld，失败 %ld，总剩余 %ld", (long)okCount, (long)(weakSelf.accounts.count - okCount), (long)totalBalance];
                if (lastError.length > 0) status = [status stringByAppendingFormat:@"\n%@", lastError];
                weakSelf.refreshCreditButton.enabled = YES;
                weakSelf.statusLabel.text = status;
                [weakSelf log:@"%@", status];
                [weakSelf reloadAccounts];
            }
        }];
    }
}

- (void)reloadAccounts {
    self.accounts = [NSMutableArray arrayWithArray:[WBAccountStore shared].accounts];
    [self.tableView reloadData];
    if (self.accounts.count == 0) {
        self.statusLabel.text = @"暂无账号，请先登录";
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.accounts.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    WBAccountCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AccountCell" forIndexPath:indexPath];
    WBAccount *account = self.accounts[indexPath.row];
    cell.titleLabel.text = [NSString stringWithFormat:@"%@  %@", account.nickname, account.phone];
    NSString *detail = account.lastMessage.length > 0 ? account.lastMessage : @"尚未签到";
    NSString *balanceText = account.balanceFetched ? [NSString stringWithFormat:@"%ld", (long)account.balance] : @"未获取";
    NSString *creditText = account.creditFetched ? [NSString stringWithFormat:@"%ld", (long)account.credit] : @"未获取";
    cell.detailLabel.text = [NSString stringWithFormat:@"%@\n剩余积分 %@  今日积分 %@", detail, balanceText, creditText];
    cell.accessoryType = UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    WBAccount *account = self.accounts[indexPath.row];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:account.nickname message:account.phone preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"立即签到" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        self.statusLabel.text = @"正在签到…";
        __weak typeof(self) weakSelf = self;
        [[WBSigninClient shared] signInAccount:account completion:^(BOOL ok, NSString *message, NSDictionary *payload) {
            NSString *logLine = [NSString stringWithFormat:@"签到结果 %@：%@", ok ? @"成功" : @"失败", message];
            (void)payload;
            weakSelf.statusLabel.text = message;
            [weakSelf log:@"%@", logLine];
            [weakSelf reloadAccounts];
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"一键完成此账号每日任务" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [self runDailyForAccount:account];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"删除账号" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        [[WBAccountStore shared] removeAccountWithId:account.accountId];
        [self log:@"已删除账号：%@", account.phone];
        [self reloadAccounts];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    [self presentViewController:sheet animated:YES completion:nil];
}

@end
