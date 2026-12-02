// The signature on the main menu, in the style of the revival's Signature.java: "iOS PORT", a bat between two
// steel lines, "BY THIJS2004" in the game's font, and a small line with the build and the Android revival's
// credit; it fades in at the bottom centre while the engine reports the menu.
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#include "java.h"

static NSString *g_fontDir;
static UIView *g_shown;

@interface SignatureView : UIView
@end
@implementation SignatureView
- (void)drawRect:(CGRect)r {
    CGContextRef c = UIGraphicsGetCurrentContext();
    UIColor *steel = [UIColor colorWithRed:160 / 255.0 green:182 / 255.0 blue:204 / 255.0 alpha:1];
    CGFloat w = self.bounds.size.width * 0.5;
    NSShadow *sh = [NSShadow new];
    sh.shadowColor = [UIColor colorWithWhite:0 alpha:0.9];
    sh.shadowBlurRadius = 10;
    sh.shadowOffset = CGSizeMake(0, 2);
    NSDictionary *title = @{NSFontAttributeName : [UIFont systemFontOfSize:30 weight:UIFontWeightBold], NSKernAttributeName : @(30 * 0.42),
                            NSForegroundColorAttributeName : [UIColor colorWithRed:0.95 green:0.96 blue:0.97 alpha:1], NSShadowAttributeName : sh};
    NSString *t = @"iOS PORT";
    CGSize ts = [t sizeWithAttributes:title];
    [t drawAtPoint:CGPointMake(w - ts.width * 0.5 + 30 * 0.21, 36 - 30) withAttributes:title];
    CGFloat y = 52, gap = 32;
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c, CGSizeZero, 4, [UIColor colorWithWhite:0 alpha:0.8].CGColor);
    CGContextSetStrokeColorWithColor(c, steel.CGColor);
    CGContextSetLineWidth(c, 1.2);
    CGContextMoveToPoint(c, w - 150, y); CGContextAddLineToPoint(c, w - gap, y);
    CGContextMoveToPoint(c, w + gap, y); CGContextAddLineToPoint(c, w + 150, y);
    CGContextStrokePath(c);
    static const float bat[13][2] = {{0, -.16f}, {.07f, -.16f}, {.12f, -.36f}, {.17f, -.1f}, {.34f, -.16f}, {.62f, -.3f}, {1, -.04f},
                                     {.8f, .02f}, {.72f, .24f}, {.52f, .1f}, {.4f, .3f}, {.24f, .14f}, {0, .4f}};
    CGFloat s = 26;
    CGContextMoveToPoint(c, w + bat[0][0] * s, y + bat[0][1] * s);
    for (int i = 1; i < 13; i++) CGContextAddLineToPoint(c, w + bat[i][0] * s, y + bat[i][1] * s);
    for (int i = 11; i >= 1; i--) CGContextAddLineToPoint(c, w - bat[i][0] * s, y + bat[i][1] * s);
    CGContextClosePath(c);
    CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
    UIFont *font = nil;
    NSString *ttf = [g_fontDir stringByAppendingPathComponent:@"AccidentalPresidency.ttf"];
    CGDataProviderRef dp = CGDataProviderCreateWithFilename(ttf.fileSystemRepresentation);
    if (dp) {
        CGFontRef f = CGFontCreateWithDataProvider(dp);
        if (f) { font = (__bridge_transfer UIFont *)CTFontCreateWithGraphicsFont(f, 17, NULL, NULL); CGFontRelease(f); }
        CGDataProviderRelease(dp);
    }
    if (!font) font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    sh.shadowBlurRadius = 6;
    sh.shadowOffset = CGSizeMake(0, 1);
    NSDictionary *by = @{NSFontAttributeName : font, NSKernAttributeName : @(17 * 0.3), NSForegroundColorAttributeName : steel, NSShadowAttributeName : sh};
    NSString *b = @"BY THIJS2004";
    CGSize bs = [b sizeWithAttributes:by];
    [b drawAtPoint:CGPointMake(w - bs.width * 0.5, 84 - font.ascender) withAttributes:by];
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
    NSString *small = [NSString stringWithFormat:@"BUILD %@  ·  ANDROID REVIVAL BY REDMEMORIES", build];
    NSDictionary *sm = @{NSFontAttributeName : [UIFont systemFontOfSize:9 weight:UIFontWeightSemibold], NSKernAttributeName : @(1.5),
                         NSForegroundColorAttributeName : [steel colorWithAlphaComponent:0.75], NSShadowAttributeName : sh};
    CGSize ss = [small sizeWithAttributes:sm];
    [small drawAtPoint:CGPointMake(w - ss.width * 0.5, 96) withAttributes:sm];
}
@end

static UIView *root_view(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) return ((UIWindowScene *)s).keyWindow.rootViewController.view;
    return nil;
}

static JValue onMenu(JObject *self, const JValue *a) {
    (void)self;
    BOOL show = a[0].z;
    dispatch_async(dispatch_get_main_queue(), ^{
        // In the window next to the game view, not inside it: the game view's layer is the CAMetalLayer the game
        // thread presents into, and changing its sublayers from the main thread races with that.
        UIView *root = root_view().window;
        if (show && !g_shown && root) {
            SignatureView *v = [[SignatureView alloc] initWithFrame:CGRectMake(0, 0, 340, 112)];
            v.opaque = NO;
            v.backgroundColor = UIColor.clearColor;
            v.userInteractionEnabled = NO;
            v.center = CGPointMake(root.bounds.size.width * 0.5, root.bounds.size.height - 6 - 56);
            v.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin;
            v.alpha = 0;
            v.transform = CGAffineTransformMakeTranslation(0, 10);
            [root addSubview:v];
            [UIView animateWithDuration:0.9 animations:^{ v.alpha = 1; v.transform = CGAffineTransformIdentity; }];
            g_shown = v;
        } else if (!show && g_shown) {
            UIView *v = g_shown;
            g_shown = nil;
            [UIView animateWithDuration:0.3 animations:^{ v.alpha = 0; } completion:^(BOOL f) { [v removeFromSuperview]; }];
        }
    });
    JValue r = {0};
    return r;
}

void signature_setup(const char *dataDir) {
    g_fontDir = [@(dataDir) stringByAppendingPathComponent:@"data"];
    jni_define("com/redmemories/tdkr/Signature", "onMenu", "(Z)V", true, onMenu);
}
