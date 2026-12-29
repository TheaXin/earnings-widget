//  牛马鼓励器 · 桌面小组件原生壳
//  Objective-C + WebKit，玻璃层使用 SwiftUI 和 AppKit（仅需 Command Line Tools）
//  - 无边框透明悬浮窗，常驻桌面（可跨 Space）
//  - JS ←→ 原生 状态持久化 / 拖拽 / 尺寸切换 / 打开控制台

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <CoreGraphics/CGWindowLevel.h>
#import "WidgetGlass-Swift.h"

static NSString *const kAppDirName = @"NiuMaWidget";
/* 卡片四周留给阴影的透明边距，与 CSS --pad 一致。
   8.5 = 系统桌面小组件的内缩量：窗口 360×180 里真正画出来的卡片是 343×163，
   照这个数做，本组件才能和旁边那些系统小组件严丝合缝地对齐。 */
static const CGFloat kPad = 8.5;

typedef NS_ENUM(NSInteger, NMWCardKind) {
    NMWCardKindSmall = 0,
    NMWCardKindMedium = 1,
    NMWCardKindLarge = 2
};

static NSSize NMWCardSize(NMWCardKind kind) {
    switch (kind) {
        // 按系统桌面小组件的实测卡片尺寸来（窗口 180/360/360 减去两侧各 8.5 的内缩）：
        // 隔壁那些系统组件画出来的卡片就是 343×163、343×343，跟它们必须在同一档
        case NMWCardKindSmall:  return NSMakeSize(163, 163);   // 小：正方形
        case NMWCardKindMedium: return NSMakeSize(343, 163);   // 中：横向长方形
        case NMWCardKindLarge:  return NSMakeSize(343, 343);   // 大：大正方形
    }
    return NSMakeSize(343, 163);
}

// 与 CSS --r-card 对齐：small 24px，其余 28px（系统组件实测圆角）
static CGFloat NMWCardRadius(NMWCardKind kind) {
    return (kind == NMWCardKindSmall) ? 24.0 : 28.0;
}

#pragma mark - 状态存储

static NSString *NMWStateFilePath(void) {
    static NSString *path = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSURL *> *urls = [[NSFileManager defaultManager]
            URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask];
        NSURL *dir = [urls.firstObject URLByAppendingPathComponent:kAppDirName isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:dir
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:nil];
        path = [[dir URLByAppendingPathComponent:@"state.json"] path];
    });
    return path;
}

static NSString *NMWLoadStateJSON(void) {
    NSString *s = [NSString stringWithContentsOfFile:NMWStateFilePath()
                                            encoding:NSUTF8StringEncoding
                                               error:nil];
    return (s.length > 0) ? s : @"null";
}

static BOOL NMWSaveStateJSON(NSString *json) {
    if (json.length == 0) return NO;
    return [json writeToFile:NMWStateFilePath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static NSMutableDictionary *NMWLoadStateDict(void) {
    NSData *d = [NMWLoadStateJSON() dataUsingEncoding:NSUTF8StringEncoding];
    id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [obj isKindOfClass:[NSDictionary class]] ? [obj mutableCopy] : [NSMutableDictionary dictionary];
}

static NSURL *NMWAppResource(NSString *name) {
    NSURL *res = [[NSBundle mainBundle] resourceURL];
    if (!res) return nil;
    NSURL *u = [[res URLByAppendingPathComponent:@"app"] URLByAppendingPathComponent:name];
    return [[NSFileManager defaultManager] fileExistsAtPath:u.path] ? u : nil;
}

// 诊断日志：写入 /tmp/niuma-widget.log，只为排查窗口可见性问题
static void NMWLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n",
                      [[NSDate date].description substringWithRange:NSMakeRange(11,8)], msg];
    FILE *f = fopen("/tmp/niuma-widget.log", "a");
    if (f) { fputs(line.UTF8String, f); fclose(f); }
}

#pragma mark - 控制器

@interface NMWController : NSObject <WKScriptMessageHandler>
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) WKWebView *web;
@property (nonatomic, strong) NMWBackdrop *backdrop;
@property (nonatomic, readonly) NSView *glass;
@property (nonatomic, strong) NSWindow *dashWindow;
@property (nonatomic, strong) WKWebView *dashWeb;
@property (nonatomic, assign) NMWCardKind kind;
@property (nonatomic, strong) NSTimer *dragTimer;
@property (nonatomic, assign) NSPoint dragStartMouse;
@property (nonatomic, assign) NSPoint dragStartOrigin;
- (void)toggleVisible;
- (void)setKind:(NMWCardKind)kind;
- (void)openDashboard;
- (void)resetPosition;
- (void)persistUIFrame;
@end

@implementation NMWController

- (instancetype)init {
    self = [super init];
    if (self) {
        _kind = NMWCardKindMedium;
        NSDictionary *state = NMWLoadStateDict();
        NSDictionary *ui = [state[@"ui"] isKindOfClass:[NSDictionary class]] ? state[@"ui"] : nil;
        if ([ui[@"cardSize"] isKindOfClass:[NSString class]]) {
            NSString *raw = ui[@"cardSize"];
            if ([raw isEqualToString:@"small"]) _kind = NMWCardKindSmall;
            else if ([raw isEqualToString:@"large"]) _kind = NMWCardKindLarge;
        }
        [self buildPanel];
        [self applySizeAnimated:NO];
        BOOL restored = NO;
        if ([ui[@"x"] isKindOfClass:[NSNumber class]] && [ui[@"y"] isKindOfClass:[NSNumber class]]) {
            NSPoint p = NSMakePoint([ui[@"x"] doubleValue], [ui[@"y"] doubleValue]);
            /* 用"这个坐标落在哪块屏"来选屏，而不是 NSScreen.mainScreen
               （它跟鼠标位置走：鼠标在外接屏上启动，卡片就会跳到那块屏的角落）。 */
            NSScreen *host = [NSScreen mainScreen];
            for (NSScreen *s in [NSScreen screens]) {
                if (NSPointInRect(p, s.frame)) { host = s; break; }
            }
            NSRect vf = host.visibleFrame;
            NSRect f = _panel.frame;
            // 保证整张卡片落在可见区域内（换过显示器/窗口尺寸变化后可能越界）
            if (p.x + f.size.width > NSMinX(vf) + 80.0 && p.x < NSMaxX(vf) - 80.0) {
                CGFloat x = MIN(MAX(p.x, NSMinX(vf) + 4.0), NSMaxX(vf) - f.size.width - 4.0);
                CGFloat y = MIN(MAX(p.y, NSMinY(vf) + 4.0), NSMaxY(vf) - f.size.height - 4.0);
                [_panel setFrameOrigin:NSMakePoint(x, y)];
                restored = YES;
            }
        }
        if (!restored) [self resetPosition];
        [_backdrop configure:state];
        NMWLog(@"ready frame=%@", NSStringFromRect(_panel.frame));
    }
    return self;
}

- (WKWebViewConfiguration *)makeConfig {
    WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
    WKUserContentController *uc = [[WKUserContentController alloc] init];
    [uc addScriptMessageHandler:self name:@"niuma"];

    NSString *inject = [NSString stringWithFormat:
        @"window.__NIUMA_STATE__ = %@;\nwindow.__NIUMA_NATIVE__ = true;\nwindow.__NMW_GLASS__ = %@;\n",
        NMWLoadStateJSON(), [self appearanceJSON]];
    [uc addUserScript:[[WKUserScript alloc] initWithSource:inject
                                            injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                         forMainFrameOnly:YES]];
    cfg.userContentController = uc;

    // 允许 file:// 页面读取同目录资源
    if (@available(macOS 10.15, *)) { }
    return cfg;
}

- (void)styleWebView:(WKWebView *)wv {
    @try {
        [wv setValue:@NO forKey:@"drawsBackground"];
    } @catch (NSException *e) { }
    if (@available(macOS 12.0, *)) {
        wv.underPageBackgroundColor = [NSColor clearColor];
    }
}

- (void)buildPanel {
    NSSize card = NMWCardSize(_kind);
    NSRect rect = NSMakeRect(0, 0, card.width + kPad * 2, card.height + kPad * 2);

    _panel = [[NSPanel alloc] initWithContentRect:rect
                                        styleMask:(NSWindowStyleMaskBorderless |
                                                   NSWindowStyleMaskNonactivatingPanel |
                                                   NSWindowStyleMaskFullSizeContentView)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    _panel.opaque = NO;
    _panel.backgroundColor = [NSColor clearColor];
    _panel.hasShadow = NO;               // 阴影由 CSS 绘制，避免透明窗口怪影
    _panel.level = NSFloatingWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorStationary |
                                NSWindowCollectionBehaviorIgnoresCycle |
                                NSWindowCollectionBehaviorFullScreenAuxiliary;
    _panel.hidesOnDeactivate = NO;
    _panel.movableByWindowBackground = NO;
    _panel.acceptsMouseMovedEvents = YES;
    _panel.releasedWhenClosed = NO;

    _web = [[WKWebView alloc] initWithFrame:rect configuration:[self makeConfig]];
    [self styleWebView:_web];
    _web.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // ---- 玻璃层：真正的系统级背景磨砂（CSS 的 backdrop-filter 拿不到桌面像素）----
    NSView *host = [[NSView alloc] initWithFrame:rect];
    host.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    __weak typeof(self) weakSelf = self;
    _backdrop = [[NMWBackdrop alloc] initWithPanel:_panel inset:kPad publish:^(NSDictionary *info) {
        [weakSelf publishAppearance];
    }];
    [host addSubview:_backdrop.view];
    [host addSubview:_web];
    _panel.contentView = host;

    NSURL *url = NMWAppResource(@"widget.html");
    if (url) {
        [_web loadFileURL:url allowingReadAccessToURL:[url URLByDeletingLastPathComponent]];
        NMWLog(@"load %@", url.path);
    } else {
        NMWLog(@"widget.html NOT FOUND in %@", [[NSBundle mainBundle] resourceURL].path);
    }
    [_panel orderFrontRegardless];
    // 上次退出时如果是"已固定"，启动就该直接沉在桌面层，而不是先闪一下浮窗
    {
        NSDictionary *st = NMWLoadStateDict();
        NSDictionary *ui0 = [st[@"ui"] isKindOfClass:[NSDictionary class]] ? st[@"ui"] : nil;
        if ([ui0[@"locked"] isKindOfClass:[NSNumber class]] && [ui0[@"locked"] boolValue]) [self applyLockLayer:YES];
    }
    NMWLog(@"panel frame=%@ visible=%d screen=%@ level=%.0f",
           NSStringFromRect(_panel.frame), _panel.isVisible,
           NSStringFromRect([NSScreen mainScreen].visibleFrame), (double)_panel.level);
}

- (void)applySizeAnimated:(BOOL)animated {
    NSSize card = NMWCardSize(_kind);
    NSSize newSize = NSMakeSize(card.width + kPad * 2, card.height + kPad * 2);
    NSRect f = _panel.frame;
    CGFloat topY = NSMaxY(f);
    f.size = newSize;
    f.origin = NSMakePoint(f.origin.x, topY - newSize.height);
    [_panel setFrame:f display:YES animate:animated];
    [self clampToScreen];
    [_backdrop setRadius:NMWCardRadius(_kind)];
}

- (void)clampToScreen {
    NSScreen *screen = _panel.screen ?: [NSScreen mainScreen];
    NSRect vf = screen.visibleFrame;
    NSRect f = _panel.frame;
    CGFloat x = MIN(MAX(f.origin.x, NSMinX(vf) + 4.0), NSMaxX(vf) - f.size.width - 4.0);
    CGFloat y = MIN(MAX(f.origin.y, NSMinY(vf) + 4.0), NSMaxY(vf) - f.size.height - 4.0);
    if (x != f.origin.x || y != f.origin.y) {
        [_panel setFrameOrigin:NSMakePoint(x, y)];
    }
}

#pragma mark 玻璃

- (NSView *)glass { return _backdrop.material; }

// Keep the effective appearance out of state.json. A wallpaper change must not
// overwrite the user's choice, refresh the income counter or restart a phrase.
- (NSString *)appearanceJSON {
    NSData *data = [NSJSONSerialization dataWithJSONObject:_backdrop.info ?: @{} options:0 error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"{}";
}

- (void)publishAppearance {
    NSString *js = [NSString stringWithFormat:
        @"window.__NMW_GLASS__ = %@; window.NMW?.setBackdrop?.(window.__NMW_GLASS__); window.NMWD?.setBackdrop?.(window.__NMW_GLASS__);",
        [self appearanceJSON]];
    // Opt-in local measurement, no screenshots or wallpaper paths.
    if (getenv("NMW_MEASURE_STYLE")) {
        js = [js stringByAppendingString:@"if(window.NMW)requestAnimationFrame(()=>requestAnimationFrame(()=>window.webkit.messageHandlers.niuma.postMessage({type:'stylePainted',tone:document.documentElement.dataset.textTone,hue:getComputedStyle(document.documentElement).getPropertyValue('--h')})));"];
    }
    [_web evaluateJavaScript:js completionHandler:nil];
    [_dashWeb evaluateJavaScript:js completionHandler:nil];
}

- (void)setKind:(NMWCardKind)kind {
    _kind = kind;
    [self applySizeAnimated:YES];
    [self persistUIFrame];
}

- (void)resetPosition {
    /* 没有记录位置时（首次启动）固定放到主屏右下，不看鼠标在哪块屏 */
    NSScreen *screen = [NSScreen screens].firstObject ?: [NSScreen mainScreen];
    NSRect vf = screen.visibleFrame;
    NSRect f = _panel.frame;
    [_panel setFrameOrigin:NSMakePoint(NSMaxX(vf) - f.size.width - 16,
                                       NSMinY(vf) + 16)];
}

- (void)toggleVisible {
    if (_panel.isVisible) [_panel orderOut:nil];
    else { [_panel orderFrontRegardless]; [_backdrop refresh]; }
}

#pragma mark 锁定层级

/* 固定之后这张卡就不再是"浮窗"，而是桌面上的一块：
   层级压到桌面图标之上、所有普通窗口之下，于是任何 App 窗口都会盖住它。
   顺带解决了"白字压在浅色窗口上必糊"——它底下永远只可能是壁纸。
   解除固定则回到 FloatingWindowLevel，方便拖动和交互。 */
- (void)applyLockLayer:(BOOL)locked {
    NSWindowLevel target = locked
        ? (NSWindowLevel)(kCGDesktopIconWindowLevel + 1)
        : NSFloatingWindowLevel;
    if (_panel.level == target) return;
    _panel.level = target;
    // 层级一变，窗口顺序可能被系统重排，重新抬到本层级最前
    [_panel orderFrontRegardless];
    NMWLog(@"locked=%d level=%d", locked, (int)_panel.level);
}

#pragma mark 拖拽

- (void)startDrag {
    [_backdrop drag:YES];
    _dragStartMouse = [NSEvent mouseLocation];
    _dragStartOrigin = _panel.frame.origin;
    [_dragTimer invalidate];
    __weak typeof(self) weakSelf = self;
    _dragTimer = [NSTimer timerWithTimeInterval:1.0 / 120.0 repeats:YES block:^(NSTimer *t) {
        [weakSelf followDrag];
    }];
    // 拖拽期间 runloop 处于 eventTracking 模式，必须加入 common modes
    [[NSRunLoop mainRunLoop] addTimer:_dragTimer forMode:NSRunLoopCommonModes];
}

- (void)followDrag {
    NSPoint m = [NSEvent mouseLocation];
    CGFloat nx = _dragStartOrigin.x + (m.x - _dragStartMouse.x);
    CGFloat ny = _dragStartOrigin.y + (m.y - _dragStartMouse.y);

    NSScreen *screen = _panel.screen ?: [NSScreen mainScreen];
    // Choose the display under the pointer before clamping, so a narrow
    // panel can cross the seam even when the old display still contains most of it.
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSPointInRect(m, candidate.frame)) { screen = candidate; break; }
    }
    NSRect vf = screen.visibleFrame;
    NSSize sz = _panel.frame.size;
    nx = MIN(MAX(nx, NSMinX(vf) - sz.width + 90.0), NSMaxX(vf) - 90.0);
    ny = MIN(MAX(ny, NSMinY(vf) - sz.height + 90.0), NSMaxY(vf) - 40.0);
    [_panel setFrameOrigin:NSMakePoint(nx, ny)];
}

- (void)endDrag {
    [_dragTimer invalidate];
    _dragTimer = nil;
    [_backdrop drag:NO];
    [self persistUIFrame];
}

- (void)persistUIFrame {
    NSMutableDictionary *state = NMWLoadStateDict();
    NSMutableDictionary *ui = [state[@"ui"] isKindOfClass:[NSDictionary class]]
        ? [state[@"ui"] mutableCopy] : [NSMutableDictionary dictionary];
    ui[@"cardSize"] = (_kind == NMWCardKindSmall) ? @"small"
                    : (_kind == NMWCardKindLarge) ? @"large" : @"medium";
    ui[@"x"] = @(_panel.frame.origin.x);
    ui[@"y"] = @(_panel.frame.origin.y);
    state[@"ui"] = ui;
    NSData *d = [NSJSONSerialization dataWithJSONObject:state options:0 error:nil];
    if (d) NMWSaveStateJSON([[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]);
}

#pragma mark 控制台

- (void)openDashboard {
    if (_dashWindow) {
        if (_dashWindow.isMiniaturized) [_dashWindow deminiaturize:nil];
        [_dashWindow makeKeyAndOrderFront:nil];
        [_dashWindow orderFrontRegardless];
        [NSApp activateIgnoringOtherApps:YES];
        return;
    }
    NSURL *url = NMWAppResource(@"dashboard.html");
    if (!url) { NMWLog(@"dashboard.html NOT FOUND"); return; }
    NMWLog(@"opening dashboard %@", url.path);

    NSRect rect = NSMakeRect(0, 0, 1020, 780);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:rect
                                             styleMask:(NSWindowStyleMaskTitled |
                                                        NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskMiniaturizable |
                                                        NSWindowStyleMaskResizable)
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    w.contentMinSize = NSMakeSize(420, 420);
    w.title = @"牛马鼓励器 · 控制台";
    w.titlebarAppearsTransparent = YES;
    w.titleVisibility = NSWindowTitleHidden;
    w.releasedWhenClosed = NO;
    w.level = NSFloatingWindowLevel;          // macOS 26 上跨应用激活不可靠，靠层级保证可见
    w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                           NSWindowCollectionBehaviorFullScreenAuxiliary;
    [w center];

    WKWebView *wv = [[WKWebView alloc] initWithFrame:rect configuration:[self makeConfig]];
    [self styleWebView:wv];
    wv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    w.contentView = wv;
    [wv loadFileURL:url allowingReadAccessToURL:[url URLByDeletingLastPathComponent]];

    [w makeKeyAndOrderFront:nil];
    [w orderFrontRegardless];
    [NSApp activateIgnoringOtherApps:YES];
    _dashWindow = w;
    _dashWeb = wv;
    NMWLog(@"dashboard window frame=%@ visible=%d", NSStringFromRect(w.frame), w.isVisible);
}

#pragma mark JS 消息

- (void)userContentController:(WKUserContentController *)ucc didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *body = message.body;
    NSString *type = [body[@"type"] isKindOfClass:[NSString class]] ? body[@"type"] : nil;
    if (!type) return;

    if (!message.frameInfo.isMainFrame) return;
    if ([type isEqualToString:@"stylePainted"] && message.webView == _web && getenv("NMW_MEASURE_STYLE")) {
        fprintf(stderr, "style %.3f %s %ld %s\n", NSDate.date.timeIntervalSince1970,
                [body[@"tone"] isEqual:@"dark"] ? "black" : "white", (long)[body[@"hue"] integerValue],
                [_backdrop.info[@"source"] UTF8String]);
        return;
    }
    if ([type isEqualToString:@"appearanceReady"]) {
        if (message.webView == _web || message.webView == _dashWeb) [self publishAppearance];
        return;
    }
    if ([type isEqualToString:@"wallpaperMinute"]) {
        if (message.webView == _web && (_panel.isVisible || _dashWindow.isVisible)) [_backdrop refresh];
        return;
    }
    if ([type isEqualToString:@"requestWallpaperAccess"]) {
        if (message.webView != _dashWeb || ![_backdrop.info[@"source"] isEqual:@"denied"]) return;
        if (@available(macOS 14, *)) {
            // Only this explicit user gesture can open the permission prompt.
            if (!CGPreflightScreenCaptureAccess()) CGRequestScreenCaptureAccess();
            [_backdrop refresh];
        }
        return;
    }
    if ([type isEqualToString:@"saveConfig"] ||
        [type isEqualToString:@"adjustWater"] ||
        [type isEqualToString:@"setWaterDay"] ||
        [type isEqualToString:@"setLocked"]) {
        NSMutableDictionary *state = NMWLoadStateDict();
        if ([type isEqualToString:@"saveConfig"]) {
            NSDictionary *data = body[@"data"];
            if (message.webView != _dashWeb || ![data isKindOfClass:[NSDictionary class]] ||
                ![NSJSONSerialization isValidJSONObject:data]) return;
            NSArray *payKeys = @[@"hourly", @"start", @"end", @"lunchEnabled", @"lunchStart", @"lunchEnd", @"offDays"];
            NSMutableDictionary *before = [NSMutableDictionary dictionary], *after = [NSMutableDictionary dictionary];
            for (NSString *key in payKeys) {
                if (state[key] ?: data[key]) before[key] = state[key] ?: data[key];
                if (data[key] ?: state[key]) after[key] = data[key] ?: state[key];
            }
            NSMutableArray *history = [state[@"payHistory"] isKindOfClass:[NSArray class]] ? [state[@"payHistory"] mutableCopy] : [NSMutableArray array];
            if (!history.count) [history addObject:@{@"date": @"0001-01-01", @"config": before, @"estimated": @YES}];
            if (![before isEqual:after]) {
                NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
                fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
                fmt.dateFormat = @"yyyy-MM-dd";
                NSString *today = [fmt stringFromDate:[NSDate date]];
                NSString *effective = [data[@"effectiveDate"] isKindOfClass:[NSString class]] ? data[@"effectiveDate"] : today;
                NSDate *parsed = [fmt dateFromString:effective];
                if (!parsed || ![[fmt stringFromDate:parsed] isEqual:effective] || [effective compare:today] == NSOrderedDescending) effective = today;
                for (NSDictionary *version in history) {
                    if ([version[@"date"] compare:effective] == NSOrderedDescending) {
                        NSNumber *request = [body[@"request"] isKindOfClass:[NSNumber class]] ? body[@"request"] : @0;
                        [message.webView evaluateJavaScript:[NSString stringWithFormat:@"window.NMWD.saveResult(%@,false)", request] completionHandler:nil];
                        return;
                    }
                }
                // Inserting a past version must not silently override later, already recorded changes.
                NSIndexSet *same = [history indexesOfObjectsPassingTest:^BOOL(NSDictionary *v, NSUInteger i, BOOL *stop) { return [v[@"date"] isEqual:effective]; }];
                [history removeObjectsAtIndexes:same];
                [history addObject:@{@"date": effective, @"config": after}];
                [history sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"date"] compare:b[@"date"]]; }];
            }
            state[@"payHistory"] = history;
            NSArray *keys = @[@"hourly", @"payUnit", @"payInput", @"start", @"end",
                @"lunchEnabled", @"lunchStart", @"lunchEnd", @"payday", @"offDays",
                @"hue", @"currency", @"milkTea", @"rewardName", @"rewardUnit", @"glass", @"face", @"textTone", @"themeHex",
                @"glassHex", @"glassTransparency", @"sampleWallpaperLayer", @"followWallpaperHue",
                @"waterGoal", @"cupMl", @"texts", @"quips", @"quipChoices", @"quipInterval", @"dayOverrides"];
            for (NSString *key in keys) {
                if (data[key]) state[key] = data[key];
            }
        } else if ([type isEqualToString:@"setLocked"]) {
            if (message.webView != _web || ![body[@"locked"] isKindOfClass:[NSNumber class]]) return;
            NSMutableDictionary *ui = [state[@"ui"] isKindOfClass:[NSDictionary class]]
                ? [state[@"ui"] mutableCopy] : [NSMutableDictionary dictionary];
            ui[@"locked"] = @([body[@"locked"] boolValue]);
            state[@"ui"] = ui;
        } else {
            if (message.webView != _web && message.webView != _dashWeb) return;
            BOOL editingDay = [type isEqualToString:@"setWaterDay"];
            if (editingDay && message.webView != _dashWeb) return;
            NSNumber *delta = editingDay ? @0 : body[@"delta"];
            if (![delta isKindOfClass:[NSNumber class]] ||
                (!editingDay && delta.doubleValue != 1 && delta.doubleValue != -1)) return;
            NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
            NSDateComponents *day = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                                fromDate:[NSDate date]];
            NSString *key = [NSString stringWithFormat:@"%ld-%ld-%ld", (long)day.year, (long)day.month, (long)day.day];
            NSString *todayKey = key;
            if (editingDay) {
                NSString *date = [body[@"date"] isKindOfClass:[NSString class]] ? body[@"date"] : @"";
                NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
                fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; fmt.dateFormat = @"yyyy-MM-dd";
                NSDate *parsed = [fmt dateFromString:date];
                NSNumber *count = body[@"cups"], *goal = body[@"goal"], *ml = body[@"cupMl"];
                if (!parsed || ![[fmt stringFromDate:parsed] isEqual:date] || [parsed compare:[NSDate date]] == NSOrderedDescending ||
                    ![count isKindOfClass:[NSNumber class]] || count.integerValue < 0 || count.integerValue > 99 ||
                    ![goal isKindOfClass:[NSNumber class]] || goal.integerValue < 1 || goal.integerValue > 12 ||
                    ![ml isKindOfClass:[NSNumber class]] || ml.integerValue < 1 || ml.integerValue > 5000) return;
                NSDateComponents *c = [calendar components:NSCalendarUnitYear|NSCalendarUnitMonth|NSCalendarUnitDay fromDate:parsed];
                key = [NSString stringWithFormat:@"%ld-%ld-%ld", (long)c.year, (long)c.month, (long)c.day];
            }
            NSDictionary *water = [state[@"water"] isKindOfClass:[NSDictionary class]] ? state[@"water"] : @{};
            NSMutableDictionary *log = [state[@"waterLog"] isKindOfClass:[NSDictionary class]]
                ? [state[@"waterLog"] mutableCopy] : [NSMutableDictionary dictionary];
            id previous = [key isEqual:water[@"date"]] ? water[@"cups"] : log[key];
            NSInteger count = [previous isKindOfClass:[NSNumber class]] ? [previous integerValue] : 0;
            count = MAX(0, MIN(99, count));
            NSNumber *cups = editingDay ? @([body[@"cups"] integerValue]) : @(MAX(0, MIN(99, count + delta.integerValue)));
            if ([key isEqual:todayKey]) state[@"water"] = @{@"date": key, @"cups": cups};
            NSMutableDictionary *meta = [state[@"waterMeta"] isKindOfClass:[NSDictionary class]] ? [state[@"waterMeta"] mutableCopy] : [NSMutableDictionary dictionary];
            if (editingDay || !meta[key]) meta[key] = @{@"goal": editingDay ? body[@"goal"] : (state[@"waterGoal"] ?: @4), @"cupMl": editingDay ? body[@"cupMl"] : (state[@"cupMl"] ?: @500)};
            state[@"waterMeta"] = meta;
            log[key] = cups;
            if (log.count > 180) {
                NSArray *dates = [[log allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
                    return [a compare:b options:NSNumericSearch];
                }];
                for (NSString *date in dates) {
                    if (log.count <= 180) break;
                    if (![date isEqual:key]) { [log removeObjectForKey:date]; [meta removeObjectForKey:date]; }
                }
            }
            state[@"waterLog"] = log;
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:state options:0 error:nil];
        if (!data) return;
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        BOOL saved = NMWSaveStateJSON(json);
        NSNumber *request = [body[@"request"] isKindOfClass:[NSNumber class]] ? body[@"request"] : @0;
        NSString *reply = [NSString stringWithFormat:@"window.NMWD && window.NMWD.saveResult(%@,%@)", request, saved ? @"true" : @"false"];
        [message.webView evaluateJavaScript:reply completionHandler:nil];
        if (!saved) {
            [message.webView evaluateJavaScript:@"if (!window.NMWD) alert('保存失败，请检查磁盘空间后重试。')" completionHandler:nil];
            return;
        }
        [_web evaluateJavaScript:[NSString stringWithFormat:@"window.NMW && window.NMW.applyExternal(%@)", json]
               completionHandler:nil];
        [_dashWeb evaluateJavaScript:[NSString stringWithFormat:@"window.NMWD && window.NMWD.setStore(%@)", json]
                   completionHandler:nil];

        if ([type isEqualToString:@"saveConfig"]) {
            [_backdrop configure:state];
        } else if ([type isEqualToString:@"setLocked"]) {
            [self applyLockLayer:[body[@"locked"] boolValue]];
        }
    } else if ([type isEqualToString:@"dragBegin"]) {
        [self startDrag];
    } else if ([type isEqualToString:@"dragEnd"]) {
        [self endDrag];
    } else if ([type isEqualToString:@"openDashboard"]) {
        [self openDashboard];
    } else if ([type isEqualToString:@"resize"]) {
        NSString *s = [body[@"size"] isKindOfClass:[NSString class]] ? body[@"size"] : nil;
        if ([s isEqualToString:@"small"]) [self setKind:NMWCardKindSmall];
        else if ([s isEqualToString:@"medium"]) [self setKind:NMWCardKindMedium];
        else if ([s isEqualToString:@"large"]) [self setKind:NMWCardKindLarge];
    } else if ([type isEqualToString:@"themeChanged"]) {
        // 控制台改了主题 → 让小组件按"当前内存里的 state"重绘即可。
        // 注意不能调 reloadFromStore：它读的是 document 启动时注入的 __NIUMA_STATE__ 快照，
        // 是一份旧数据，会把刚刚 save 进来的新色相覆盖回去（表现为换色后组件不变色）。
        [_web evaluateJavaScript:@"window.NMW && window.NMW.repaint()" completionHandler:nil];
    } else if ([type isEqualToString:@"exportBackup"]) {
        if (message.webView != _dashWeb) return;
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.nameFieldStringValue = @"NiuMaWidget-backup.json";
        panel.allowsOtherFileTypes = NO;
        [panel beginSheetModalForWindow:_dashWindow completionHandler:^(NSModalResponse response) {
            if (response != NSModalResponseOK) return;
            NSError *error = nil;
            BOOL ok = [NMWLoadStateJSON() writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:&error];
            [self.dashWeb evaluateJavaScript:ok ? @"saveStatus('备份已导出')" : @"saveStatus('备份导出失败，请重试')" completionHandler:nil];
        }];
    } else if ([type isEqualToString:@"pullState"]) {
        if (message.webView != _dashWeb) return;
        if ([_backdrop.info[@"source"] isEqual:@"denied"]) [_backdrop refresh];
        // 控制台每次获得焦点都拉一次真实状态：它的内存副本是启动时的快照，
        // 不刷新的话，之后一保存就会把小组件上刚点的喝水杯数覆盖掉。
        NSDictionary *cur = NMWLoadStateDict();
        NSData *d = [NSJSONSerialization dataWithJSONObject:cur options:0 error:nil];
        NSString *json = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
        [_dashWeb evaluateJavaScript:[NSString stringWithFormat:@"window.NMWD && window.NMWD.setStore(%@)", json]
                   completionHandler:nil];
    } else if ([type isEqualToString:@"quit"]) {
        [NSApp terminate:nil];
    }
}

@end

#pragma mark - AppDelegate

@interface NMWAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NMWController *controller;
@property (nonatomic, strong) NSStatusItem *statusItem;
@end

@implementation NMWAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.controller = [[NMWController alloc] init];
    [self buildMenu];

    // 支持 `--dashboard` 直接进控制台（延后到 runloop 起来后再开窗）
    // 也支持用哨兵文件触发，方便从 Finder/脚本启动时打开控制台
    NSString *flag = @"/tmp/niuma-open-dashboard";
    BOOL wantDash = [NSProcessInfo.processInfo.arguments containsObject:@"--dashboard"];
    if (!wantDash && [[NSFileManager defaultManager] fileExistsAtPath:flag]) {
        [[NSFileManager defaultManager] removeItemAtPath:flag error:nil];
        wantDash = YES;
    }
    if (wantDash) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self.controller openDashboard];
        });
    }
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [self.controller openDashboard];
    return YES;
}

- (void)buildMenu {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSImage *img = [NSImage imageWithSystemSymbolName:@"figure.walk.motion"
                            accessibilityDescription:@"牛马鼓励器"];
    img.template = YES;
    self.statusItem.button.image = img;

    NSMenu *menu = [[NSMenu alloc] init];

    NSMenuItem *show = [[NSMenuItem alloc] initWithTitle:@"显示 / 隐藏小组件"
                                                  action:@selector(toggleWidget)
                                           keyEquivalent:@"w"];
    show.target = self;
    [menu addItem:show];

    NSMenuItem *dash = [[NSMenuItem alloc] initWithTitle:@"打开控制台…"
                                                  action:@selector(openDash)
                                           keyEquivalent:@","];
    dash.target = self;
    [menu addItem:dash];

    [menu addItem:[NSMenuItem separatorItem]];

    NSArray<NSString *> *sizeTitles = @[@"小组件尺寸：小", @"小组件尺寸：中", @"小组件尺寸：大"];
    for (NSInteger i = 0; i < sizeTitles.count; i++) {
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:sizeTitles[i]
                                                    action:@selector(pickSize:)
                                             keyEquivalent:@""];
        it.tag = i;
        it.target = self;
        it.state = (i == self.controller.kind) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:it];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *reset = [[NSMenuItem alloc] initWithTitle:@"回到右下角"
                                                   action:@selector(resetPos)
                                            keyEquivalent:@""];
    reset.target = self;
    [menu addItem:reset];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"退出牛马鼓励器"
                                                  action:@selector(quitApp)
                                           keyEquivalent:@"q"];
    quit.target = self;
    [menu addItem:quit];

    self.statusItem.menu = menu;
}

- (void)toggleWidget { [self.controller toggleVisible]; }
- (void)openDash { [self.controller openDashboard]; }
- (void)quitApp { [NSApp terminate:nil]; }

- (void)resetPos {
    [self.controller resetPosition];
    [self.controller persistUIFrame];
}

- (void)pickSize:(NSMenuItem *)sender {
    [self.controller setKind:(NMWCardKind)sender.tag];
    for (NSMenuItem *it in sender.menu.itemArray) {
        if (it.action == @selector(pickSize:)) {
            it.state = (it.tag == sender.tag) ? NSControlStateValueOn : NSControlStateValueOff;
        }
    }
}

- (void)applicationWillTerminate:(NSNotification *)note {
    [self.controller persistUIFrame];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return NO; }

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        NMWAppDelegate *delegate = [[NMWAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
