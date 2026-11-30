// Settings: frame rate, resolution, FPS counter, controller. Opened from the home-screen icon (long-press -> Settings) or from inside the game.
#import <UIKit/UIKit.h>
#import "settings.h"

static NSUserDefaults *D(void) { return NSUserDefaults.standardUserDefaults; }

int setting_fps(void) { NSInteger v = [D() integerForKey:@"fps"]; return v == 30 || v == 60 ? (int)v : 120; }   // 120 unless chosen otherwise
int setting_resolution(void) { NSInteger v = [D() integerForKey:@"resolution"]; return v == 75 || v == 50 ? (int)v : 100; }
BOOL setting_fps_counter(void) { return [D() boolForKey:@"fpsCounter"]; }
BOOL setting_controller(void) { return [D() objectForKey:@"controller"] ? [D() boolForKey:@"controller"] : YES; }

@implementation SettingsVC {
    UISegmentedControl *_fps, *_res;
    UISwitch *_counter, *_controller;
    int _startFps, _startRes;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }

static UILabel *label(NSString *t, CGFloat size, UIFontWeight w) {
    UILabel *l = [UILabel new];
    l.text = t;
    l.font = [UIFont systemFontOfSize:size weight:w];
    l.textColor = UIColor.whiteColor;
    l.numberOfLines = 0;
    return l;
}

- (UIView *)row:(NSString *)title detail:(NSString *)detail control:(UIView *)control {
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[label(title, 17, UIFontWeightSemibold)]];
    texts.axis = UILayoutConstraintAxisVertical;
    if (detail) {
        UILabel *d = label(detail, 13, UIFontWeightRegular);
        d.textColor = [UIColor colorWithWhite:1 alpha:0.6];
        [texts addArrangedSubview:d];
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[texts, control]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 16;
    [control setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [control setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return row;
}

static UISegmentedControl *segments(NSArray *items, NSUInteger selected) {
    UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:items];
    s.selectedSegmentIndex = selected;
    s.selectedSegmentTintColor = [UIColor colorWithRed:0.30 green:0.42 blue:0.56 alpha:1];
    [s setTitleTextAttributes:@{NSForegroundColorAttributeName : UIColor.whiteColor} forState:UIControlStateNormal];
    return s;
}
static UISwitch *toggle(BOOL on) {
    UISwitch *s = [UISwitch new];
    s.on = on;
    s.onTintColor = [UIColor colorWithRed:0.30 green:0.42 blue:0.56 alpha:1];
    return s;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.07 alpha:1];
    _startFps = setting_fps();
    _startRes = setting_resolution();
    _fps = segments(@[@"30", @"60", @"120"], _startFps == 30 ? 0 : _startFps == 120 ? 2 : 1);
    _res = segments(@[@"100%", @"75%", @"50%"], _startRes == 75 ? 1 : _startRes == 50 ? 2 : 0);
    _counter = toggle(setting_fps_counter());
    _controller = toggle(setting_controller());

    UILabel *title = label(@"Settings", 28, UIFontWeightBold);
    NSArray *rows = @[
        title,
        [self row:@"Frame rate" detail:@"120 uses the full ProMotion refresh rate" control:_fps],
        [self row:@"Resolution" detail:@"Lower is faster, with a slightly softer image" control:_res],
        [self row:@"FPS counter" detail:nil control:_counter],
        [self row:@"Controller" detail:@"Use a paired controller; touch the screen to go back to touch controls" control:_controller],
    ];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *cfg = [UIButtonConfiguration filledButtonConfiguration];
    cfg.title = self.gameRunning ? @"Done" : @"Play";
    cfg.baseBackgroundColor = [UIColor colorWithRed:0.30 green:0.42 blue:0.56 alpha:1];
    cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(10, 28, 10, 28);
    done.configuration = cfg;
    [done addTarget:self action:@selector(done) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:done];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    [scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
        [scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor],
    ]];
}

- (void)done {
    int fps = _fps.selectedSegmentIndex == 0 ? 30 : _fps.selectedSegmentIndex == 2 ? 120 : 60;
    int res = _res.selectedSegmentIndex == 1 ? 75 : _res.selectedSegmentIndex == 2 ? 50 : 100;
    [D() setInteger:fps forKey:@"fps"];
    [D() setInteger:res forKey:@"resolution"];
    [D() setBool:_counter.on forKey:@"fpsCounter"];
    [D() setBool:_controller.on forKey:@"controller"];
    BOOL needsRestart = self.gameRunning && (fps != _startFps || res != _startRes);
    if (!needsRestart) { if (self.onDone) self.onDone(); return; }
    // Frame rate and resolution are set when the engine starts (like the revival, which
    // restarted the game after saving): close the game so it opens with them next time.
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Restart needed"
        message:@"Frame rate and resolution apply when the game starts. The game closes now; open it again to play with the new settings. Your progress is saved."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Close game" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { exit(0); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { if (self.onDone) self.onDone(); }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
