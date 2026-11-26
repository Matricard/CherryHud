// MIT License - Copyright (c) 2026 Mathieu Ricard
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <ServiceManagement/ServiceManagement.h>
#import <os/lock.h>
#import <objc/runtime.h>
#include <sys/sysctl.h>

#define MAX_TIMESTAMPS 1024

static NSImage* g_updateBadgeImage = nil;
static BOOL s_hasPermission = NO;

static NSImage* GetUpdateBadgeImage(void) {
    if (g_updateBadgeImage) return g_updateBadgeImage;

    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    NSArray<NSString *> *candidates = @[
        [bundlePath stringByAppendingPathComponent:@"Contents/Resources/Assets/update-icon.png"],
        [bundlePath stringByAppendingPathComponent:@"Assets/update-icon.png"],
        @"Assets/update-icon.png",
        @"CherryHud/Assets/update-icon.png"
    ];

    for (NSString *path in candidates) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            g_updateBadgeImage = [[NSImage alloc] initWithContentsOfFile:path];
            if (g_updateBadgeImage) {
                [g_updateBadgeImage setSize:NSMakeSize(18, 18)];
                return g_updateBadgeImage;
            }
        }
    }

    // High resolution in-memory fallback (72px / 18pt)
    int width = 72;
    int height = 72;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, width * 4, colorSpace, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);

    if (ctx) {
        CGContextSetAllowsAntialiasing(ctx, true);
        CGContextSetShouldAntialias(ctx, true);
        CGContextClearRect(ctx, CGRectMake(0, 0, width, height));

        // Orange circle (#FF9F0A)
        CGFloat pad = 2.0;
        CGRect circleRect = CGRectMake(pad, pad, width - 2 * pad, height - 2 * pad);
        CGContextSetRGBFillColor(ctx, 1.0, 0.6235, 0.0392, 1.0);
        CGContextFillEllipseInRect(ctx, circleRect);

        // White download icon
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 1.0);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        CGContextSetLineWidth(ctx, 5.5);

        CGFloat cx = width / 2.0;

        // Tray
        CGFloat trayY = 17.0;
        CGFloat trayW = 14.0;
        CGContextMoveToPoint(ctx, cx - trayW, trayY);
        CGContextAddLineToPoint(ctx, cx + trayW, trayY);
        CGContextStrokePath(ctx);

        // Arrow stem
        CGFloat stemTop = 53.0;
        CGFloat stemBottom = 27.0;
        CGContextMoveToPoint(ctx, cx, stemTop);
        CGContextAddLineToPoint(ctx, cx, stemBottom);
        CGContextStrokePath(ctx);

        // Arrowhead
        CGFloat arrowW = 12.0;
        CGFloat arrowH = 39.0;
        CGContextMoveToPoint(ctx, cx - arrowW, arrowH);
        CGContextAddLineToPoint(ctx, cx, stemBottom);
        CGContextAddLineToPoint(ctx, cx + arrowW, arrowH);
        CGContextStrokePath(ctx);

        CGImageRef cgImage = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);

        if (cgImage) {
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:cgImage];
            [rep setSize:NSMakeSize(18, 18)];
            CGImageRelease(cgImage);

            g_updateBadgeImage = [[NSImage alloc] initWithSize:NSMakeSize(18, 18)];
            [g_updateBadgeImage addRepresentation:rep];
        }
    }

    return g_updateBadgeImage;
}

static void CheckAndSetMenuItemBadge(NSMenuItem *item) {
    if (!item) return;
    NSString *title = [item title];
    if (!title) return;
    if ([title localizedCaseInsensitiveContainsString:@"update"] ||
        [title localizedCaseInsensitiveContainsString:@"mettre à jour"] ||
        [title localizedCaseInsensitiveContainsString:@"mise à jour"]) {
        NSImage *badge = GetUpdateBadgeImage();
        if (badge && [item image] != badge) {
            [item setImage:badge];
        }
    }
}

static void ScanMenuForUpdateItem(NSMenu *menu) {
    if (!menu) return;
    for (NSMenuItem *item in [menu itemArray]) {
        CheckAndSetMenuItemBadge(item);
        if (item.hasSubmenu) {
            ScanMenuForUpdateItem(item.submenu);
        }
    }
}

__attribute__((constructor))
static void FpsMonitor_LibraryInit(void) {
    @autoreleasepool {
        [[NSProcessInfo processInfo] setProcessName:@"CherryHud"];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

        [nc addObserverForName:NSMenuDidBeginTrackingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            NSMenu *menu = [note object];
            if ([menu isKindOfClass:[NSMenu class]]) {
                ScanMenuForUpdateItem(menu);
            }
        }];

        [nc addObserverForName:NSMenuDidAddItemNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            NSDictionary *userInfo = [note userInfo];
            NSNumber *indexNum = userInfo[@"NSMenuItemIndex"];
            NSMenu *menu = [note object];
            if ([menu isKindOfClass:[NSMenu class]] && indexNum) {
                NSInteger idx = [indexNum integerValue];
                if (idx >= 0 && idx < [menu numberOfItems]) {
                    CheckAndSetMenuItemBadge([menu itemAtIndex:idx]);
                }
            }
        }];

        [nc addObserverForName:NSMenuDidChangeItemNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            NSDictionary *userInfo = [note userInfo];
            NSNumber *indexNum = userInfo[@"NSMenuItemIndex"];
            NSMenu *menu = [note object];
            if ([menu isKindOfClass:[NSMenu class]] && indexNum) {
                NSInteger idx = [indexNum integerValue];
                if (idx >= 0 && idx < [menu numberOfItems]) {
                    CheckAndSetMenuItemBadge([menu itemAtIndex:idx]);
                }
            }
        }];
    }
}

@interface FpsMonitor : NSObject <SCStreamOutput, SCStreamDelegate>
@property (atomic) double currentFps;
@property (atomic) double currentFrametime;
@property (atomic) BOOL isGameActive;
@property (atomic) pid_t currentPid;
@property (atomic) pid_t lastGamePid;
@property (atomic) BOOL fpsCaptureEnabled;
@property (nonatomic, copy) NSString *trackedAppName;
@property (nonatomic, copy) NSString *trackedAppBundleId;
@property (nonatomic, copy) NSString *lastGameName;
- (void)start;
- (void)stop;
- (void)checkActiveWindow;
- (double)readFps;
- (double)readCurrentFrametime;
- (double)consumePeakFrametime;
@end

static NSMutableArray<NSString *> *s_customBlacklist = nil;
static os_unfair_lock s_blacklistLock = OS_UNFAIR_LOCK_INIT;

static NSMutableArray<NSString *> *s_customWhitelist = nil;
static os_unfair_lock s_whitelistLock = OS_UNFAIR_LOCK_INIT;

static BOOL IsInCustomBlacklist(NSRunningApplication *app) {
    if (!app) return NO;
    NSString *bundleId = (app.bundleIdentifier ?: @"").lowercaseString;
    NSString *appName = (app.localizedName ?: @"").lowercaseString;
    NSString *execName = (app.executableURL.lastPathComponent ?: @"").lowercaseString;
    NSString *bundleName = (app.bundleURL.lastPathComponent ?: @"").lowercaseString;

    os_unfair_lock_lock(&s_blacklistLock);
    if (!s_customBlacklist || s_customBlacklist.count == 0) {
        os_unfair_lock_unlock(&s_blacklistLock);
        return NO;
    }

    for (NSString *entry in s_customBlacklist) {
        if (entry.length == 0) continue;
        if ([bundleId isEqualToString:entry] ||
            [appName isEqualToString:entry] ||
            [execName isEqualToString:entry] ||
            [bundleName isEqualToString:entry]) {
            os_unfair_lock_unlock(&s_blacklistLock);
            return YES;
        }
    }
    os_unfair_lock_unlock(&s_blacklistLock);
    return NO;
}

static BOOL IsInCustomWhitelist(NSRunningApplication *app) {
    if (!app) return NO;
    NSString *bundleId = (app.bundleIdentifier ?: @"").lowercaseString;
    NSString *appName = (app.localizedName ?: @"").lowercaseString;
    NSString *execName = (app.executableURL.lastPathComponent ?: @"").lowercaseString;
    NSString *bundleName = (app.bundleURL.lastPathComponent ?: @"").lowercaseString;

    os_unfair_lock_lock(&s_whitelistLock);
    if (!s_customWhitelist || s_customWhitelist.count == 0) {
        os_unfair_lock_unlock(&s_whitelistLock);
        return NO;
    }

    for (NSString *entry in s_customWhitelist) {
        if (entry.length == 0) continue;
        if ([bundleId isEqualToString:entry] ||
            [appName isEqualToString:entry] ||
            [execName isEqualToString:entry] ||
            [bundleName isEqualToString:entry]) {
            os_unfair_lock_unlock(&s_whitelistLock);
            return YES;
        }
    }
    os_unfair_lock_unlock(&s_whitelistLock);
    return NO;
}

static BOOL IsGameApplication(NSRunningApplication *app, SCWindow *targetWindow) {
    if (!app) return NO;
    if (app.processIdentifier == getpid()) return NO;

    // 0. Whitelist check: If app is explicitly whitelisted by user, it is ALWAYS treated as a game!
    if (IsInCustomWhitelist(app)) {
        return YES;
    }

    NSString *bundleId = (app.bundleIdentifier ?: @"").lowercaseString;
    NSString *appName = (app.localizedName ?: @"").lowercaseString;
    NSString *bundlePath = (app.bundleURL.path ?: @"").lowercaseString;
    NSString *execPath = (app.executableURL.path ?: @"").lowercaseString;

    // 1. Explicit Exclusions: System apps, browsers, dev tools, productivity, launchers, stores
    static NSArray<NSString *> *excludedPrefixes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excludedPrefixes = @[
            @"com.apple.",
            @"com.google.",
            @"com.microsoft.",
            @"com.jetbrains.",
            @"com.danpristupov.fork",
            @"dev.zed.zed",
            @"com.sublimetext.",
            @"com.sublimemerge",
            @"com.valvesoftware.steam",
            @"net.battle.app",
            @"com.epicgames.epicgameslauncher",
            @"com.gog.galaxy",
            @"com.heroicgameslauncher",
            @"com.isaacmarovitz.whisky",
            @"org.mozilla.firefox",
            @"com.brave.browser",
            @"company.thebrowser.arc",
            @"com.tinyspeck.slackmacgap",
            @"com.hnc.discord",
            @"ru.keepcoder.telegram",
            @"net.whatsapp.whatsapp",
            @"com.spotify.client",
            @"com.postmanlabs.mac",
            @"com.github.wez.wezterm",
            @"com.mitchellh.ghostty",
            @"com.googlecode.iterm2"
        ];
    });

    // 2. Check macOS Official App Category: public.app-category.games
    // (Checked first so legitimate Apple Arcade / App Store games are recognized)
    if (app.bundleURL) {
        NSBundle *bundle = [NSBundle bundleWithURL:app.bundleURL];
        if (bundle) {
            NSString *category = [bundle objectForInfoDictionaryKey:@"LSApplicationCategoryType"];
            if ([category isKindOfClass:[NSString class]] &&
                [category.lowercaseString containsString:@"games"]) {
                return YES;
            }
        }
    }

    for (NSString *prefix in excludedPrefixes) {
        if ([bundleId hasPrefix:prefix] || [bundleId containsString:prefix]) {
            return NO;
        }
    }

    // 3. Known Game Stores, Launchers, and Game Folders (specifically games, NOT the launchers themselves)
    if ([bundlePath containsString:@"/steamapps/"] ||
        [bundlePath containsString:@"/epic games/"] ||
        [bundlePath containsString:@"/gog galaxy/"] ||
        [bundlePath containsString:@"/whisky/"] ||
        [bundlePath containsString:@"/crossover/"] ||
        [bundlePath containsString:@"/heroic/"] ||
        [bundlePath containsString:@"/games/"] ||
        [bundlePath containsString:@"/jeux/"] ||
        [execPath containsString:@"/steamapps/"] ||
        [execPath containsString:@"/whisky/"] ||
        [execPath containsString:@"/crossover/"]) {
        return YES;
    }

    // 4. Known Game Publishers, Engines, and Platforms
    static NSArray<NSString *> *gameKeywords = nil;
    static dispatch_once_t kwToken;
    dispatch_once(&kwToken, ^{
        gameKeywords = @[
            @"blizzard", @"warcraft", @"starcraft", @"diablo", @"overwatch", @"hearthstone",
            @"riotgames", @"leagueoflegends", @"valorant",
            @"ea.mac", @"electronicarts", @"origin",
            @"feralinteractive", @"aspyr",
            @"valve", @"dota", @"cs2", @"counter-strike",
            @"larian", @"baldursgate", @"divinity",
            @"unity", @"unreal", @"godot",
            @"roblox", @"minecraft", @"mojang",
            @"wine64", @"wine", @"wineserver", @"gptk", @"d3d",
            @"rpcs3", @"ryujinx", @"dolphin", @"pcsx2", @"retroarch", @"ppsspp", @"duckstation",
            @"finalfantasy", @"residentevil", @"deathstranding", @"cyberpunk", @"hades",
            @"no man's sky", @"nomanssky", @"liesofp", @"tomb raider", @"civilization"
        ];
    });

    for (NSString *kw in gameKeywords) {
        if ([bundleId containsString:kw] || [appName containsString:kw] || [execPath containsString:kw]) {
            return YES;
        }
    }

    return NO;
}

@implementation FpsMonitor {
    SCStream *_stream;
    dispatch_queue_t _queue;
    NSTimer *_pollTimer;
    pid_t _currentPid;
    
    os_unfair_lock _lock;
    NSTimeInterval _timestamps[MAX_TIMESTAMPS];
    int _tsHead;
    int _tsCount;
    NSTimeInterval _lastFrameWallTime;
    NSTimeInterval _prevFrameTime;
    double _intervalPeakFrametime;

    BOOL _isRunning;
    BOOL _isQueryingContent;
    BOOL _fpsCaptureEnabled;
}

static BOOL s_initialFpsCaptureEnabled = NO;

- (instancetype)init {
    self = [super init];
    if (self) {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        _queue = dispatch_queue_create("com.cherryhud.fpsmonitor", attr);
        _lock = OS_UNFAIR_LOCK_INIT;
        _trackedAppName = @"";
        _trackedAppBundleId = @"";
        _currentFps = 0.0;
        _currentFrametime = 0.0;
        _intervalPeakFrametime = 0.0;
        _currentPid = 0;
        _lastGamePid = 0;
        _lastGameName = @"";
        _tsHead = 0;
        _tsCount = 0;
        _prevFrameTime = 0.0;
        _lastFrameWallTime = 0.0;
        _isGameActive = NO;
        _isQueryingContent = NO;
        _fpsCaptureEnabled = s_initialFpsCaptureEnabled;
    }
    return self;
}

- (BOOL)fpsCaptureEnabled {
    @synchronized (self) {
        return _fpsCaptureEnabled;
    }
}

- (void)setFpsCaptureEnabled:(BOOL)enabled {
    @synchronized (self) {
        if (_fpsCaptureEnabled == enabled) return;
        _fpsCaptureEnabled = enabled;
        if (!enabled) {
            if (_stream != nil) {
                [_stream stopCaptureWithCompletionHandler:nil];
                _stream = nil;
            }
            os_unfair_lock_lock(&_lock);
            self.currentFps = 0.0;
            self.currentFrametime = 0.0;
            _intervalPeakFrametime = 0.0;
            _tsCount = 0;
            _prevFrameTime = 0.0;
            os_unfair_lock_unlock(&_lock);
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self checkActiveWindow];
            });
        }
    }
}

- (void)start {
    @synchronized (self) {
        if (_isRunning) return;
        _isRunning = YES;
        _lastFrameWallTime = [NSDate timeIntervalSinceReferenceDate];
        _prevFrameTime = 0.0;
        _intervalPeakFrametime = 0.0;
        _tsHead = 0;
        _tsCount = 0;
        _isQueryingContent = NO;

        dispatch_async(dispatch_get_main_queue(), ^{
            [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                                   selector:@selector(onAppActivated:)
                                                                       name:NSWorkspaceDidActivateApplicationNotification
                                                                     object:nil];
            [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                                   selector:@selector(onAppTerminated:)
                                                                       name:NSWorkspaceDidTerminateApplicationNotification
                                                                     object:nil];

            [self checkActiveWindow];

            // Gentle fallback polling every 1.5s on common runloop modes (never blocks menu tracking)
            self->_pollTimer = [NSTimer timerWithTimeInterval:1.5
                                                       target:self
                                                     selector:@selector(checkActiveWindow)
                                                     userInfo:nil
                                                      repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self->_pollTimer forMode:NSRunLoopCommonModes];
        });
    }
}

- (void)onAppActivated:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        // Debounce workspace transitions by 150ms to allow WindowServer space animation to complete
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkActiveWindow) object:nil];
        [self performSelector:@selector(checkActiveWindow) withObject:nil afterDelay:0.15];
    });
}

- (void)onAppTerminated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app && app.processIdentifier == self.lastGamePid) {
        self.lastGamePid = 0;
    }
}

- (void)stop {
    @synchronized (self) {
        if (!_isRunning) return;
        _isRunning = NO;

        dispatch_async(dispatch_get_main_queue(), ^{
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkActiveWindow) object:nil];
            [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
            [self->_pollTimer invalidate];
            self->_pollTimer = nil;
        });

        if (_stream) {
            [_stream stopCaptureWithCompletionHandler:nil];
            _stream = nil;
        }
        _currentPid = 0;
        self.currentFps = 0.0;
        self.currentFrametime = 0.0;
        _intervalPeakFrametime = 0;
        _tsCount = 0;
        _prevFrameTime = 0;
        self.isGameActive = NO;
        _isQueryingContent = NO;
    }
}

static BOOL IsExcludedApp(NSRunningApplication *app) {
    if (!app) return YES;
    if (app.processIdentifier == getpid()) return YES;

    // 0. User custom blacklist ALWAYS takes precedence
    if (IsInCustomBlacklist(app)) {
        return YES;
    }

    // User custom whitelist overrides system exclusions
    if (IsInCustomWhitelist(app)) {
        return NO;
    }

    // If officially marked as a game, it is never excluded
    if (app.bundleURL) {
        NSBundle *bundle = [NSBundle bundleWithURL:app.bundleURL];
        if (bundle) {
            NSString *category = [bundle objectForInfoDictionaryKey:@"LSApplicationCategoryType"];
            if ([category isKindOfClass:[NSString class]] &&
                [category.lowercaseString containsString:@"games"]) {
                return NO;
            }
        }
    }

    NSString *bundleId = (app.bundleIdentifier ?: @"").lowercaseString;
    static NSArray<NSString *> *excludedPrefixes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excludedPrefixes = @[
            @"com.apple.",
            @"com.google.",
            @"com.microsoft.",
            @"com.jetbrains.",
            @"com.danpristupov.fork",
            @"dev.zed.zed",
            @"com.sublimetext.",
            @"com.sublimemerge",
            @"com.valvesoftware.steam",
            @"net.battle.app",
            @"com.epicgames.epicgameslauncher",
            @"com.gog.galaxy",
            @"com.heroicgameslauncher",
            @"com.isaacmarovitz.whisky",
            @"org.mozilla.firefox",
            @"com.brave.browser",
            @"company.thebrowser.arc",
            @"com.tinyspeck.slackmacgap",
            @"com.hnc.discord",
            @"ru.keepcoder.telegram",
            @"net.whatsapp.whatsapp",
            @"com.spotify.client",
            @"com.postmanlabs.mac",
            @"com.github.wez.wezterm",
            @"com.mitchellh.ghostty",
            @"com.googlecode.iterm2"
        ];
    });

    for (NSString *prefix in excludedPrefixes) {
        if ([bundleId hasPrefix:prefix] || [bundleId containsString:prefix]) {
            return YES;
        }
    }
    return NO;
}

- (void)checkActiveWindow {
    if (!_isRunning) return;

    NSRunningApplication *frontApp = [[NSWorkspace sharedWorkspace] frontmostApplication];
    NSString *appName = frontApp.localizedName ?: @"";

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    os_unfair_lock_lock(&_lock);
    if (now - _lastFrameWallTime > 1.2 && self.currentFps > 0) {
        self.currentFps = 0.0;
        self.currentFrametime = 0.0;
        _intervalPeakFrametime = 0.0;
        _tsCount = 0;
        _prevFrameTime = 0.0;
    }
    os_unfair_lock_unlock(&_lock);

    if (!frontApp || frontApp.processIdentifier == getpid()) {
        return;
    }

    @synchronized (self) {
        self.trackedAppName = appName;
        self.trackedAppBundleId = frontApp.bundleIdentifier ?: @"";
    }

    // 1. FAST-PATH: Synchronous check (0.001ms)
    // Check exclusion first so blacklisted apps or system exclusions are ignored immediately
    if (IsExcludedApp(frontApp)) {
        self.isGameActive = NO;
        if (self->_stream != nil) {
            [self->_stream stopCaptureWithCompletionHandler:nil];
            self->_stream = nil;
        }
        self->_currentPid = 0;
        os_unfair_lock_lock(&self->_lock);
        self.currentFps = 0.0;
        self.currentFrametime = 0.0;
        self->_intervalPeakFrametime = 0.0;
        self->_tsCount = 0;
        self->_prevFrameTime = 0.0;
        os_unfair_lock_unlock(&self->_lock);
        return;
    }

    BOOL isKnownGame = IsGameApplication(frontApp, nil);
    if (isKnownGame) {
        // Definitively a game (WoW, Steam games, etc.) - mark active IMMEDIATELY (0ms)!
        self.isGameActive = YES;
        self->_currentPid = frontApp.processIdentifier;
        self.lastGamePid = frontApp.processIdentifier;
        self.lastGameName = appName;
    }

    // ------------------------------------------------------------------
    // If FPS capture is DISABLED, DO NOT record the screen!
    // Never query ScreenCaptureKit and never start SCStream.
    // ------------------------------------------------------------------
    if (!self.fpsCaptureEnabled) {
        if (self->_stream != nil) {
            [self->_stream stopCaptureWithCompletionHandler:nil];
            self->_stream = nil;
        }
        os_unfair_lock_lock(&self->_lock);
        self.currentFps = 0.0;
        self.currentFrametime = 0.0;
        self->_intervalPeakFrametime = 0.0;
        self->_tsCount = 0;
        self->_prevFrameTime = 0.0;
        os_unfair_lock_unlock(&self->_lock);
        return;
    }

    // If we are already capturing this exact process and stream is healthy, NO NEED to re-query ScreenCaptureKit!
    if (frontApp.processIdentifier == self->_currentPid && self->_stream != nil) {
        return;
    }

    // If Screen Recording permission has NOT been granted by the user yet,
    // do NOT query ScreenCaptureKit! Querying it without permission triggers
    // the macOS system permission dialog automatically.
    if (!CGPreflightScreenCaptureAccess() && !s_hasPermission) {
        return;
    }

    // Prevent overlapping asynchronous queries to ScreenCaptureKit
    if (_isQueryingContent) {
        return;
    }
    _isQueryingContent = YES;

    // 2. Query ScreenCaptureKit to stream the game's window (or verify fullscreen if not a known game)
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                              onScreenWindowsOnly:NO
                                                completionHandler:^(SCShareableContent *content, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_isQueryingContent = NO;
            if (!error && content != nil) {
                s_hasPermission = YES;
            } else if (error && error.code == -3801) {
                s_hasPermission = NO;
            }

            if (!self.fpsCaptureEnabled || error || !content || !self->_isRunning) {
                if (!self.fpsCaptureEnabled && self->_stream != nil) {
                    [self->_stream stopCaptureWithCompletionHandler:nil];
                    self->_stream = nil;
                }
                // Even if SCShareableContent fails or permission is missing,
                // we PRESERVE self.isGameActive = isKnownGame so the HUD stays visible over the game!
                return;
            }

            SCWindow *targetWindow = nil;
            CGFloat maxArea = 0;
            for (SCWindow *w in content.windows) {
                if (w.owningApplication.processID == frontApp.processIdentifier) {
                    CGFloat area = w.frame.size.width * w.frame.size.height;
                    if (area > maxArea && area > 100) {
                        maxArea = area;
                        targetWindow = w;
                    }
                }
            }

            // Check if frontmost application is a game (verifying window geometry if needed)
            BOOL isGame = !IsExcludedApp(frontApp) && (isKnownGame || IsGameApplication(frontApp, targetWindow));

            if (!isGame) {
                // NOT a game: Stop capture immediately
                self.isGameActive = NO;
                if (self->_stream != nil) {
                    [self->_stream stopCaptureWithCompletionHandler:nil];
                    self->_stream = nil;
                }
                self->_currentPid = 0;
                os_unfair_lock_lock(&self->_lock);
                self.currentFps = 0.0;
                self.currentFrametime = 0.0;
                self->_intervalPeakFrametime = 0.0;
                self->_tsCount = 0;
                self->_prevFrameTime = 0.0;
                os_unfair_lock_unlock(&self->_lock);
                return;
            }

            // Active game confirmed
            self.isGameActive = YES;
            self.lastGamePid = frontApp.processIdentifier;
            self.lastGameName = appName;

            if (frontApp.processIdentifier == self->_currentPid && self->_stream != nil) {
                return; // Already tracking this game stream
            }

            if (!targetWindow) {
                return;
            }

            self->_currentPid = frontApp.processIdentifier;

            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:targetWindow];
            SCStreamConfiguration *config = [[SCStreamConfiguration alloc] init];
            config.width = 64;
            config.height = 64;
            config.scalesToFit = NO;
            CGFloat winW = targetWindow.frame.size.width;
            CGFloat winH = targetWindow.frame.size.height;
            if (winW > 64 && winH > 64) {
                config.sourceRect = CGRectMake((winW - 64) / 2.0, (winH - 64) / 2.0, 64, 64);
            }
            config.minimumFrameInterval = kCMTimeZero;
            config.pixelFormat = kCVPixelFormatType_32BGRA;
            config.queueDepth = 8;
            config.showsCursor = NO;
            if (@available(macOS 13.0, *)) {
                config.capturesAudio = NO;
            }

            if (self->_stream) {
                [self->_stream updateContentFilter:filter completionHandler:nil];
                [self->_stream updateConfiguration:config completionHandler:nil];
            } else {
                NSError *streamError = nil;
                self->_stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:self];
                [self->_stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:self->_queue error:&streamError];
                if (!streamError) {
                    [self->_stream startCaptureWithCompletionHandler:nil];
                }
            }
        });
    }];
}

#pragma mark - SCStreamOutput

- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer ofType:(SCStreamOutputType)type {
    if (type != SCStreamOutputTypeScreen) return;

    // Filter out frames that are explicitly idle, blank or suspended
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFDictionaryRef attachment = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
        if (attachment) {
            CFTypeRef statusVal = CFDictionaryGetValue(attachment, (__bridge const void *)SCStreamFrameInfoStatus);
            if (statusVal) {
                NSInteger status = [(__bridge NSNumber *)statusVal integerValue];
                if (status == SCFrameStatusIdle || status == SCFrameStatusBlank || status == SCFrameStatusSuspended) {
                    return; // Screen or window content did not change
                }
            }
        }
    }

    CMTime pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer);
    double ptsSec = CMTIME_IS_VALID(pts) ? CMTimeGetSeconds(pts) : 0.0;
    NSTimeInterval wallNow = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval frameTime = (ptsSec > 0.0) ? ptsSec : wallNow;

    os_unfair_lock_lock(&_lock);

    // Measure exact frametime in milliseconds between consecutive completed frames
    if (_prevFrameTime > 0.0) {
        NSTimeInterval delta = frameTime - _prevFrameTime;
        if (delta >= 0.0005 && delta <= 0.5) {
            double ftMs = delta * 1000.0;
            if (ftMs > _intervalPeakFrametime) {
                _intervalPeakFrametime = ftMs;
            }
            self.currentFrametime = ftMs;
        }
    }
    _prevFrameTime = frameTime;
    _lastFrameWallTime = wallNow;

    // Sliding window of frames for accurate FPS
    _timestamps[_tsHead] = frameTime;
    _tsHead = (_tsHead + 1) % MAX_TIMESTAMPS;
    if (_tsCount < MAX_TIMESTAMPS) {
        _tsCount++;
    }

    // Prune timestamps older than 1.0 second
    NSTimeInterval cutoff = frameTime - 1.0;
    int tail = (_tsHead - _tsCount + MAX_TIMESTAMPS) % MAX_TIMESTAMPS;
    while (_tsCount > 0 && _timestamps[tail] < cutoff) {
        tail = (tail + 1) % MAX_TIMESTAMPS;
        _tsCount--;
    }

    if (_tsCount >= 3) {
        int newestIdx = (_tsHead - 1 + MAX_TIMESTAMPS) % MAX_TIMESTAMPS;
        NSTimeInterval newest = _timestamps[newestIdx];
        NSTimeInterval oldest = _timestamps[tail];
        double span = newest - oldest;
        if (span >= 0.25 && span <= 1.25) {
            self.currentFps = ((double)(_tsCount - 1)) / span;
        } else {
            self.currentFps = (double)_tsCount;
        }
    } else {
        self.currentFps = (double)_tsCount;
    }

    os_unfair_lock_unlock(&_lock);
}

- (double)readFps {
    os_unfair_lock_lock(&_lock);
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - _lastFrameWallTime > 1.2) {
        self.currentFps = 0.0;
        self.currentFrametime = 0.0;
        _intervalPeakFrametime = 0.0;
        _tsCount = 0;
        _prevFrameTime = 0.0;
    }
    double fps = self.currentFps;
    os_unfair_lock_unlock(&_lock);
    return fps;
}

- (double)readCurrentFrametime {
    os_unfair_lock_lock(&_lock);
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - _lastFrameWallTime > 1.2) {
        self.currentFrametime = 0.0;
    }
    double ft = self.currentFrametime;
    os_unfair_lock_unlock(&_lock);
    return ft;
}

- (double)consumePeakFrametime {
    os_unfair_lock_lock(&_lock);
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - _lastFrameWallTime > 1.2) {
        _intervalPeakFrametime = 0.0;
        self.currentFrametime = 0.0;
    }
    double peak = _intervalPeakFrametime;
    _intervalPeakFrametime = self.currentFrametime;
    os_unfair_lock_unlock(&_lock);
    return peak > 0.1 ? peak : self.currentFrametime;
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    @synchronized (self) {
        _stream = nil;
        self.currentFps = 0.0;
        self.currentFrametime = 0.0;
        _intervalPeakFrametime = 0.0;
        _tsCount = 0;
        _prevFrameTime = 0.0;
        self->_currentPid = 0;
    }
}

@end

static FpsMonitor *s_monitor = nil;
static char s_appNameBuffer[256] = {0};
static char s_appBundleIdBuffer[256] = {0};

bool FpsMonitor_HasPermission(void) {
    if (CGPreflightScreenCaptureAccess()) {
        s_hasPermission = YES;
        return true;
    }
    return s_hasPermission;
}

void FpsMonitor_CheckPermission(void) {
    if (CGPreflightScreenCaptureAccess()) {
        s_hasPermission = YES;
    }
}

void FpsMonitor_RequestPermission(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        CGRequestScreenCaptureAccess();
        if (@available(macOS 12.3, *)) {
            [SCShareableContent getShareableContentExcludingDesktopWindows:YES
                                                      onScreenWindowsOnly:YES
                                                        completionHandler:^(SCShareableContent * _Nullable content, NSError * _Nullable error) {
                if (!error && content != nil) {
                    s_hasPermission = YES;
                }
            }];
        }
    });
}

void FpsMonitor_OpenScreenCaptureSettings(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"];
        if (url) {
            [[NSWorkspace sharedWorkspace] openURL:url];
        }
    });
}

void FpsMonitor_Start(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        s_monitor = [[FpsMonitor alloc] init];
    });
    [s_monitor start];
}

void FpsMonitor_Stop(void) {
    if (s_monitor) {
        [s_monitor stop];
    }
}

bool FpsMonitor_IsGameActive(void) {
    if (!s_monitor) return false;
    return s_monitor.isGameActive;
}

static CGWindowID s_cachedGameWindowId = 0;
static pid_t s_cachedGameWindowPid = 0;

bool FpsMonitor_IsLeftMouseDown(void) {
    return (bool)CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
}

bool FpsMonitor_GetActiveGameWindowBounds(int *outX, int *outY, int *outW, int *outH) {
    if (outX) *outX = 0;
    if (outY) *outY = 0;
    if (outW) *outW = 0;
    if (outH) *outH = 0;

    if (!s_monitor || !s_monitor.isGameActive) {
        s_cachedGameWindowId = 0;
        s_cachedGameWindowPid = 0;
        return false;
    }

    pid_t targetPid = s_monitor.currentPid;
    if (targetPid <= 0) {
        NSRunningApplication *frontApp = [[NSWorkspace sharedWorkspace] frontmostApplication];
        if (frontApp && frontApp.processIdentifier != getpid()) {
            targetPid = frontApp.processIdentifier;
        }
    }
    if (targetPid <= 0) {
        s_cachedGameWindowId = 0;
        s_cachedGameWindowPid = 0;
        return false;
    }

    // Fast-path: query single cached game window directly (microsecond query)
    if (s_cachedGameWindowId > 0 && s_cachedGameWindowPid == targetPid) {
        CFArrayRef singleList = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, s_cachedGameWindowId);
        if (singleList) {
            NSArray *arr = (NSArray *)singleList;
            if (arr.count > 0) {
                NSDictionary *info = arr[0];
                NSNumber *pidNum = info[(id)kCGWindowOwnerPID];
                NSNumber *layerNum = info[(id)kCGWindowLayer];
                NSDictionary *boundsDict = info[(id)kCGWindowBounds];
                if (pidNum && [pidNum intValue] == targetPid &&
                    layerNum && [layerNum intValue] == 0 && boundsDict) {
                    CGRect rect;
                    if (CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)boundsDict, &rect)) {
                        if (rect.size.width >= 200 && rect.size.height >= 150) {
                            CFRelease(singleList);
                            if (outX) *outX = (int)round(rect.origin.x);
                            if (outY) *outY = (int)round(rect.origin.y);
                            if (outW) *outW = (int)round(rect.size.width);
                            if (outH) *outH = (int)round(rect.size.height);
                            return true;
                        }
                    }
                }
            }
            CFRelease(singleList);
        }
        s_cachedGameWindowId = 0;
        s_cachedGameWindowPid = 0;
    }

    CFArrayRef windowList = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    if (!windowList) {
        return false;
    }

    NSArray *windows = (NSArray *)windowList;
    CGRect bestBounds = CGRectZero;
    CGFloat maxArea = 0;
    CGWindowID bestId = 0;

    for (NSDictionary *info in windows) {
        NSNumber *pidNum = info[(id)kCGWindowOwnerPID];
        if (!pidNum || [pidNum intValue] != targetPid) {
            continue;
        }

        NSNumber *layerNum = info[(id)kCGWindowLayer];
        if (!layerNum || [layerNum intValue] != 0) {
            continue;
        }

        NSDictionary *boundsDict = info[(id)kCGWindowBounds];
        if (!boundsDict) {
            continue;
        }

        CGRect rect;
        if (CGRectMakeWithDictionaryRepresentation((CFDictionaryRef)boundsDict, &rect)) {
            if (rect.size.width >= 200 && rect.size.height >= 150) {
                CGFloat area = rect.size.width * rect.size.height;
                if (area > maxArea) {
                    maxArea = area;
                    bestBounds = rect;
                    NSNumber *wNum = info[(id)kCGWindowNumber];
                    if (wNum) bestId = (CGWindowID)[wNum unsignedIntValue];
                }
            }
        }
    }

    CFRelease(windowList);

    if (maxArea > 0) {
        s_cachedGameWindowId = bestId;
        s_cachedGameWindowPid = targetPid;
        if (outX) *outX = (int)round(bestBounds.origin.x);
        if (outY) *outY = (int)round(bestBounds.origin.y);
        if (outW) *outW = (int)round(bestBounds.size.width);
        if (outH) *outH = (int)round(bestBounds.size.height);
        return true;
    }

    return false;
}

double FpsMonitor_GetFps(void) {
    if (!s_monitor) return 0.0;
    return [s_monitor readFps];
}

double FpsMonitor_GetCurrentFrametime(void) {
    if (!s_monitor) return 0.0;
    return [s_monitor readCurrentFrametime];
}

double FpsMonitor_GetPeakFrametime(void) {
    if (!s_monitor) return 0.0;
    return [s_monitor consumePeakFrametime];
}

const char* FpsMonitor_GetTrackedAppName(void) {
    if (!s_monitor) return "";
    NSString *name = s_monitor.trackedAppName ?: @"";
    [name getCString:s_appNameBuffer maxLength:sizeof(s_appNameBuffer) encoding:NSUTF8StringEncoding];
    return s_appNameBuffer;
}

const char* FpsMonitor_GetTrackedAppBundleId(void) {
    if (!s_monitor) return "";
    NSString *bundleId = s_monitor.trackedAppBundleId ?: @"";
    [bundleId getCString:s_appBundleIdBuffer maxLength:sizeof(s_appBundleIdBuffer) encoding:NSUTF8StringEncoding];
    return s_appBundleIdBuffer;
}

int FpsMonitor_GetTrackedAppPid(void) {
    if (!s_monitor) return 0;
    if (s_monitor.lastGamePid > 0) return (int)s_monitor.lastGamePid;
    return (int)s_monitor.currentPid;
}

bool FpsMonitor_IsProcessAlive(int pid) {
    if (pid <= 0) return false;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (app) {
        return !app.isTerminated;
    }
    return (kill(pid, 0) == 0 || errno == EPERM);
}

bool FpsMonitor_IsAppRunning(const char *appNameUtf8) {
    if (!appNameUtf8 || strlen(appNameUtf8) == 0) return false;
    NSString *targetName = [NSString stringWithUTF8String:appNameUtf8];
    if (!targetName || targetName.length == 0) return false;

    for (NSRunningApplication *app in [[NSWorkspace sharedWorkspace] runningApplications]) {
        if (!app.isTerminated && app.localizedName && [app.localizedName isEqualToString:targetName]) {
            return true;
        }
    }
    return false;
}

static char s_runningAppsBuffer[32768];

const char* FpsMonitor_GetRunningAppNames(void) {
    @autoreleasepool {
        NSMutableSet<NSString *> *names = [NSMutableSet set];
        pid_t myPid = getpid();

        NSMutableSet<NSNumber *> *windowPids = [NSMutableSet set];
        CFArrayRef windowList = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
        if (windowList) {
            NSArray *arr = (__bridge NSArray *)windowList;
            for (NSDictionary *info in arr) {
                NSNumber *layer = info[(id)kCGWindowLayer];
                NSNumber *pid = info[(id)kCGWindowOwnerPID];
                if (layer && [layer intValue] == 0 && pid) {
                    [windowPids addObject:pid];
                }
            }
            CFRelease(windowList);
        }

        for (NSRunningApplication *app in [[NSWorkspace sharedWorkspace] runningApplications]) {
            if (app.processIdentifier == myPid) continue;
            if (app.isTerminated) continue;

            NSString *name = app.localizedName;
            if (!name || name.length == 0) continue;

            BOOL isRegular = (app.activationPolicy == NSApplicationActivationPolicyRegular);
            BOOL hasWindow = [windowPids containsObject:@(app.processIdentifier)];

            if (isRegular || hasWindow) {
                NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0) {
                    [names addObject:trimmed];
                }
            }
        }

        NSArray<NSString *> *sorted = [[names allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
        NSString *joined = [sorted componentsJoinedByString:@"\n"];
        [joined getCString:s_runningAppsBuffer maxLength:sizeof(s_runningAppsBuffer) encoding:NSUTF8StringEncoding];
        return s_runningAppsBuffer;
    }
}

void FpsMonitor_SetBlacklist(const char *newlineSeparated) {
    os_unfair_lock_lock(&s_blacklistLock);
    if (!s_customBlacklist) {
        s_customBlacklist = [[NSMutableArray alloc] init];
    } else {
        [s_customBlacklist removeAllObjects];
    }

    if (newlineSeparated != NULL && strlen(newlineSeparated) > 0) {
        NSString *raw = [NSString stringWithUTF8String:newlineSeparated];
        NSArray<NSString *> *lines = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSString *line in lines) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
            if (trimmed.length > 0) {
                [s_customBlacklist addObject:trimmed];
            }
        }
    }
    os_unfair_lock_unlock(&s_blacklistLock);

    if (s_monitor) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [s_monitor checkActiveWindow];
        });
    }
}

void FpsMonitor_SetFpsCaptureEnabled(bool enabled) {
    s_initialFpsCaptureEnabled = (BOOL)enabled;
    if (s_monitor) {
        s_monitor.fpsCaptureEnabled = (BOOL)enabled;
    }
}

bool FpsMonitor_GetFpsCaptureEnabled(void) {
    if (s_monitor) {
        return (bool)s_monitor.fpsCaptureEnabled;
    }
    return (bool)s_initialFpsCaptureEnabled;
}

void FpsMonitor_SetWhitelist(const char *newlineSeparated) {
    os_unfair_lock_lock(&s_whitelistLock);
    if (!s_customWhitelist) {
        s_customWhitelist = [[NSMutableArray alloc] init];
    } else {
        [s_customWhitelist removeAllObjects];
    }

    if (newlineSeparated != NULL && strlen(newlineSeparated) > 0) {
        NSString *raw = [NSString stringWithUTF8String:newlineSeparated];
        NSArray<NSString *> *lines = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSString *line in lines) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
            if (trimmed.length > 0) {
                [s_customWhitelist addObject:trimmed];
            }
        }
    }
    os_unfair_lock_unlock(&s_whitelistLock);

    if (s_monitor) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [s_monitor checkActiveWindow];
        });
    }
}

void FpsMonitor_GetGpuStats(double *outUtilization, double *outVramBytes) {
    if (outUtilization) *outUtilization = 0.0;
    if (outVramBytes) *outVramBytes = 0.0;

    CFMutableDictionaryRef match = IOServiceMatching("IOAccelerator");
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &it) == kIOReturnSuccess) {
        io_service_t serv;
        while ((serv = IOIteratorNext(it))) {
            CFMutableDictionaryRef props = NULL;
            if (IORegistryEntryCreateCFProperties(serv, &props, kCFAllocatorDefault, 0) == kIOReturnSuccess && props) {
                NSDictionary *dict = (__bridge NSDictionary *)props;
                NSDictionary *perf = dict[@"PerformanceStatistics"];
                if (perf) {
                    NSNumber *util = perf[@"Device Utilization %"];
                    NSNumber *vram = perf[@"In use system memory"] ?: perf[@"Alloc system memory"];
                    if (util && outUtilization) {
                        *outUtilization = [util doubleValue];
                    }
                    if (vram && outVramBytes) {
                        *outVramBytes = [vram doubleValue];
                    }
                }
                CFRelease(props);
            }
            IOObjectRelease(serv);
            break;
        }
        IOObjectRelease(it);
    }
}

bool FpsMonitor_IsLaptop(void) {
    static int s_isLaptop = -1;
    if (s_isLaptop != -1) {
        return s_isLaptop == 1;
    }

    // 1. Check IOKit AppleSmartBattery
    mach_port_t mainPort = kIOMainPortDefault;
    io_service_t batteryService = IOServiceGetMatchingService(mainPort, IOServiceMatching("AppleSmartBattery"));
    if (batteryService != IO_OBJECT_NULL) {
        IOObjectRelease(batteryService);
        s_isLaptop = 1;
        return true;
    }

    // 2. Check IOPowerSources for InternalBattery
    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    if (blob) {
        CFArrayRef list = IOPSCopyPowerSourcesList(blob);
        if (list) {
            CFIndex count = CFArrayGetCount(list);
            for (CFIndex i = 0; i < count; i++) {
                CFDictionaryRef desc = IOPSGetPowerSourceDescription(blob, CFArrayGetValueAtIndex(list, i));
                if (desc) {
                    NSString *type = (__bridge NSString *)CFDictionaryGetValue(desc, CFSTR(kIOPSTypeKey));
                    if ([type isEqualToString:(__bridge NSString *)CFSTR(kIOPSInternalBatteryType)]) {
                        CFRelease(list);
                        CFRelease(blob);
                        s_isLaptop = 1;
                        return true;
                    }
                }
            }
            CFRelease(list);
        }
        CFRelease(blob);
    }

    // 3. Fallback: check hw.model
    size_t size = 0;
    if (sysctlbyname("hw.model", NULL, &size, NULL, 0) == 0 && size > 0) {
        char *model = malloc(size);
        if (model) {
            if (sysctlbyname("hw.model", model, &size, NULL, 0) == 0) {
                NSString *modelStr = [NSString stringWithUTF8String:model];
                if ([modelStr containsString:@"MacBook"]) {
                    free(model);
                    s_isLaptop = 1;
                    return true;
                }
            }
            free(model);
        }
    }

    s_isLaptop = 0;
    return false;
}

void FpsMonitor_GetBatteryStats(int *outPercent, bool *outIsCharging) {
    if (outPercent) *outPercent = -1;
    if (outIsCharging) *outIsCharging = false;

    if (!FpsMonitor_IsLaptop()) {
        return;
    }

    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    if (!blob) return;

    CFArrayRef list = IOPSCopyPowerSourcesList(blob);
    if (list) {
        CFIndex count = CFArrayGetCount(list);
        for (CFIndex i = 0; i < count; i++) {
            CFDictionaryRef desc = IOPSGetPowerSourceDescription(blob, CFArrayGetValueAtIndex(list, i));
            if (desc) {
                NSString *type = (__bridge NSString *)CFDictionaryGetValue(desc, CFSTR(kIOPSTypeKey));
                // Only consider internal laptop battery, ignore UPS / external peripherals
                if (type && ![type isEqualToString:(__bridge NSString *)CFSTR(kIOPSInternalBatteryType)]) {
                    continue;
                }

                NSNumber *cur = (__bridge NSNumber *)CFDictionaryGetValue(desc, CFSTR(kIOPSCurrentCapacityKey));
                NSNumber *max = (__bridge NSNumber *)CFDictionaryGetValue(desc, CFSTR(kIOPSMaxCapacityKey));
                NSString *state = (__bridge NSString *)CFDictionaryGetValue(desc, CFSTR(kIOPSPowerSourceStateKey));
                NSNumber *charging = (__bridge NSNumber *)CFDictionaryGetValue(desc, CFSTR(kIOPSIsChargingKey));

                if (cur && max && [max intValue] > 0 && outPercent) {
                    *outPercent = (int)(([cur doubleValue] / [max doubleValue]) * 100.0);
                }
                if (outIsCharging) {
                    *outIsCharging = (charging && [charging boolValue]) || [state isEqualToString:(__bridge NSString *)CFSTR(kIOPSACPowerValue)];
                }
                break;
            }
        }
        CFRelease(list);
    }
    CFRelease(blob);
}

void FpsMonitor_ConfigureOverlayWindow(void *viewOrWindowPtr) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

        NSWindow *win = nil;
        if (viewOrWindowPtr) {
            id obj = (__bridge id)viewOrWindowPtr;
            if ([obj isKindOfClass:[NSWindow class]]) {
                win = (NSWindow *)obj;
            } else if ([obj isKindOfClass:[NSView class]]) {
                win = [(NSView *)obj window];
            }
        }

        if (!win) {
            for (NSWindow *w in [NSApp windows]) {
                if (w) {
                    win = w;
                    break;
                }
            }
        }

        if (!win) return;

        // Elevate window above normal windows and over fullscreen games
        [win setLevel:NSScreenSaverWindowLevel];

        // Auxiliary fullscreen collection behavior:
        // Allows the floating HUD to stay visible on top of full-screen games
        NSWindowCollectionBehavior behavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                             NSWindowCollectionBehaviorFullScreenAuxiliary |
                                             NSWindowCollectionBehaviorStationary |
                                             NSWindowCollectionBehaviorIgnoresCycle;
        [win setCollectionBehavior:behavior];

        // Do not hide when switching away from the widget
        [win setHidesOnDeactivate:NO];
    });
}

void FpsMonitor_SetOverlayVisible(void *viewOrWindowPtr, bool visible) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *win = nil;
        if (viewOrWindowPtr) {
            id obj = (__bridge id)viewOrWindowPtr;
            if ([obj isKindOfClass:[NSWindow class]]) {
                win = (NSWindow *)obj;
            } else if ([obj isKindOfClass:[NSView class]]) {
                win = [(NSView *)obj window];
            }
        }

        if (!win) {
            for (NSWindow *w in [NSApp windows]) {
                if (w && w.level == NSScreenSaverWindowLevel) {
                    win = w;
                    break;
                }
            }
        }

        if (!win) return;

        if (visible) {
            [win setLevel:NSScreenSaverWindowLevel];
            [win setAlphaValue:1.0];
            [win setIgnoresMouseEvents:NO];
            [win orderFront:nil];
        } else {
            [win setAlphaValue:0.0];
            [win setIgnoresMouseEvents:YES];
            [win orderOut:nil];
        }
    });
}

void FpsMonitor_SetApplicationIcon(const char *iconPathUtf8) {
    if (!iconPathUtf8 || strlen(iconPathUtf8) == 0) return;
    NSString *path = [NSString stringWithUTF8String:iconPathUtf8];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
        if (img) {
            [NSApp setApplicationIconImage:img];
            NSImageView *iv = [[NSImageView alloc] init];
            [iv setImage:img];
            [[NSApp dockTile] setContentView:iv];
            [[NSApp dockTile] display];
        }
    });
}

@interface CherryZoomHandler : NSObject
@property (nonatomic, assign) NSWindow *window;
@property (nonatomic, assign) NSRect preZoomFrame;
@property (nonatomic, assign) BOOL isZoomed;
- (void)toggleZoom:(id)sender;
- (void)toggleMiniaturize:(id)sender;
@end

@implementation CherryZoomHandler
- (void)toggleZoom:(id)sender {
    if (!self.window) return;
    NSScreen *screen = [self.window screen] ?: [NSScreen mainScreen];
    if (!screen) return;

    NSRect currentFrame = [self.window frame];
    NSRect vis = [screen visibleFrame];
    CGFloat maxH = vis.size.height;
    CGFloat maxW = round(maxH * (680.0 / 580.0));
    if (maxW > vis.size.width) {
        maxW = vis.size.width;
        maxH = round(maxW * (580.0 / 680.0));
    }

    // Si la fenêtre est déjà à la taille agrandie (ou marquée comme telle)
    if (self.isZoomed || fabs(currentFrame.size.height - maxH) < 8.0) {
        NSRect restoreFrame = self.preZoomFrame;
        if (restoreFrame.size.width < 680.0 || restoreFrame.size.height < 580.0) {
            restoreFrame = NSMakeRect(currentFrame.origin.x, currentFrame.origin.y, 680.0, 580.0);
        }
        [self.window setFrame:restoreFrame display:YES animate:YES];
        self.isZoomed = NO;
    } else {
        self.preZoomFrame = currentFrame;
        CGFloat targetX = round(vis.origin.x + (vis.size.width - maxW) / 2.0);
        CGFloat targetY = round(vis.origin.y + (vis.size.height - maxH) / 2.0);
        NSRect targetFrame = NSMakeRect(targetX, targetY, maxW, maxH);
        [self.window setFrame:targetFrame display:YES animate:YES];
        self.isZoomed = YES;
    }
}

- (void)toggleMiniaturize:(id)sender {
    if (!self.window) return;
    [self.window miniaturize:sender];
}
@end

void FpsMonitor_ShowAboutWindow(void *windowPtr, const char *iconPathUtf8) {
    // Capture path synchronously to avoid dangling pointer across dispatch_async
    NSString *path = (iconPathUtf8 && strlen(iconPathUtf8) > 0) ? [NSString stringWithUTF8String:iconPathUtf8] : nil;

    dispatch_async(dispatch_get_main_queue(), ^{
        // 1. S'assurer que le nom du processus est CherryHud et activation policy regular pour le dock
        [[NSProcessInfo processInfo] setProcessName:@"CherryHud"];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        if (path) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
            if (img) {
                [NSApp setApplicationIconImage:img];
                NSImageView *iv = [[NSImageView alloc] init];
                [iv setImage:img];
                [[NSApp dockTile] setContentView:iv];
                [[NSApp dockTile] display];
            }
        } else if ([NSApp applicationIconImage] != nil) {
            [[NSApp dockTile] display];
        }

        NSWindow *win = nil;
        if (windowPtr) {
            id obj = (__bridge id)windowPtr;
            if ([obj isKindOfClass:[NSWindow class]]) {
                win = (NSWindow *)obj;
            } else if ([obj isKindOfClass:[NSView class]]) {
                win = [(NSView *)obj window];
            }
        }

        if (win) {
            NSString *className = NSStringFromClass([win class]);
            if ([className containsString:@"StatusBar"] || [className containsString:@"StatusItem"] || [win level] == 25) {
                return;
            }
        }

        if (!win) {
            for (NSWindow *w in [NSApp windows]) {
                if (w && [w isVisible]) {
                    NSString *className = NSStringFromClass([w class]);
                    if ([className containsString:@"StatusBar"] || [className containsString:@"StatusItem"] || [w level] == 25 || [w level] == NSScreenSaverWindowLevel) {
                        continue;
                    }
                    win = w;
                    break;
                }
            }
        }

        if (!win) return;

        NSString *winClass = NSStringFromClass([win class]);
        if ([winClass containsString:@"StatusBar"] || [winClass containsString:@"StatusItem"] || [win level] == 25 || [win level] == NSScreenSaverWindowLevel) {
            return;
        }

        if (win) {
            if ([win isMiniaturized]) {
                [win deminiaturize:nil];
                [win makeKeyAndOrderFront:nil];
            }

            // Barre de titre transparente intégrée avec boutons classiques macOS (Fermer, Réduire, Agrandir)
            win.titlebarAppearsTransparent = YES;
            win.titleVisibility = NSWindowTitleHidden;
            win.styleMask |= NSWindowStyleMaskFullSizeContentView | NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
            [win setLevel:NSNormalWindowLevel];
            [win setMovableByWindowBackground:YES];

            // Maintien strict du ratio d'aspect (680 x 580) lors du redimensionnement et du zoom (agrandir)
            NSSize baseRatio = NSMakeSize(680.0, 580.0);
            [win setMinSize:baseRatio];
            [win setContentMinSize:baseRatio];
            [win setAspectRatio:baseRatio];
            [win setContentAspectRatio:baseRatio];

            CherryZoomHandler *handler = objc_getAssociatedObject(win, "cherry_zoom_handler");
            if (!handler) {
                handler = [[CherryZoomHandler alloc] init];
                handler.window = win;
                handler.preZoomFrame = [win frame];
                handler.isZoomed = NO;
                objc_setAssociatedObject(win, "cherry_zoom_handler", handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }

            // Rétablir les 3 boutons classiques macOS avec leur comportement natif
            NSButton *closeBtn = [win standardWindowButton:NSWindowCloseButton];
            if (closeBtn) {
                [closeBtn setHidden:NO];
                [closeBtn setEnabled:YES];
            }
            NSButton *miniBtn = [win standardWindowButton:NSWindowMiniaturizeButton];
            if (miniBtn) {
                [miniBtn setHidden:NO];
                [miniBtn setEnabled:YES];
                [miniBtn setTarget:handler];
                [miniBtn setAction:@selector(toggleMiniaturize:)];
            }
            NSButton *zoomBtn = [win standardWindowButton:NSWindowZoomButton];
            if (zoomBtn) {
                [zoomBtn setHidden:NO];
                [zoomBtn setEnabled:YES];
                [zoomBtn setMenu:nil];
                [zoomBtn setToolTip:nil];
                for (NSTrackingArea *ta in [[zoomBtn trackingAreas] copy]) {
                    [zoomBtn removeTrackingArea:ta];
                }
                [zoomBtn setTarget:handler];
                [zoomBtn setAction:@selector(toggleZoom:)];
            }

            [win setOpaque:NO];
            [win setBackgroundColor:[NSColor clearColor]];
            [win setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameVibrantDark]];

            // Flou translucide sombre, net et hautement transparent pour la fenêtre
            NSView *contentView = [win contentView];
            if (contentView) {
                NSVisualEffectView *contentVev = nil;
                for (NSView *sub in [contentView subviews]) {
                    if ([sub isKindOfClass:[NSVisualEffectView class]]) {
                        contentVev = (NSVisualEffectView *)sub;
                        break;
                    }
                }

                if (!contentVev) {
                    contentVev = [[NSVisualEffectView alloc] initWithFrame:[contentView bounds]];
                    [contentVev setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
                    [contentVev setBlendingMode:NSVisualEffectBlendingModeBehindWindow];
                    [contentVev setMaterial:NSVisualEffectMaterialHUDWindow];
                    [contentVev setState:NSVisualEffectStateActive];
                    [contentVev setAlphaValue:0.45];
                    [contentVev setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameVibrantDark]];
                    [contentView addSubview:contentVev positioned:NSWindowBelow relativeTo:nil];
                } else {
                    [contentVev setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
                    [contentVev setBlendingMode:NSVisualEffectBlendingModeBehindWindow];
                    [contentVev setMaterial:NSVisualEffectMaterialHUDWindow];
                    [contentVev setState:NSVisualEffectStateActive];
                    [contentVev setAlphaValue:0.45];
                    [contentVev setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameVibrantDark]];
                }

                // Assurer que tout autre NSVisualEffectView dans la fenêtre (barre de titre) reste également actif
                NSView *rootView = [contentView superview] ?: contentView;
                NSMutableArray *stack = [NSMutableArray arrayWithObject:rootView];
                while ([stack count] > 0) {
                    NSView *v = [stack lastObject];
                    [stack removeLastObject];
                    if ([v isKindOfClass:[NSVisualEffectView class]] && v != contentVev) {
                        NSVisualEffectView *vev = (NSVisualEffectView *)v;
                        [vev setState:NSVisualEffectStateActive];
                        [vev setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameVibrantDark]];
                    }
                    [stack addObjectsFromArray:[v subviews]];
                }
            }

            [win setLevel:NSNormalWindowLevel];
            // Désactiver le menu popup de disposition/mosaïque (Move & Resize) de macOS Sequoia
            NSWindowCollectionBehavior behavior = NSWindowCollectionBehaviorFullScreenNone;
            behavior |= (NSWindowCollectionBehavior)(1 << 12); // NSWindowCollectionBehaviorFullScreenDisallowsTiling
            [win setCollectionBehavior:behavior];
            [win setHidesOnDeactivate:NO];
            [win orderFrontRegardless];
            [win makeKeyAndOrderFront:nil];
        }

        // 2. Bring application forward over all other windows
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [NSApp activateIgnoringOtherApps:YES];
        [[NSRunningApplication currentApplication] activateWithOptions:NSApplicationActivateIgnoringOtherApps];
#pragma clang diagnostic pop
    });
}

void FpsMonitor_MinimizeWindow(void *windowPtr) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *win = nil;
        if (windowPtr) {
            id obj = (__bridge id)windowPtr;
            if ([obj isKindOfClass:[NSWindow class]]) {
                win = (NSWindow *)obj;
            } else if ([obj isKindOfClass:[NSView class]]) {
                win = [(NSView *)obj window];
            }
        }
        if (!win) {
            for (NSWindow *w in [NSApp windows]) {
                if (w && [w isVisible]) {
                    NSString *className = NSStringFromClass([w class]);
                    if ([className containsString:@"StatusBar"] || [className containsString:@"StatusItem"] || [w level] == 25 || [w level] == NSScreenSaverWindowLevel) {
                        continue;
                    }
                    win = w;
                    break;
                }
            }
        }
        if (win) {
            [win miniaturize:nil];
        }
    });
}

void FpsMonitor_HideAboutWindow(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        // Return to accessory mode (hide from Dock)
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    });
}

int FpsMonitor_SetLaunchAtLogin(int enable) {
    if (@available(macOS 13.0, *)) {
        SMAppService *service = [SMAppService mainAppService];
        NSError *error = nil;
        if (enable) {
            if (service.status == SMAppServiceStatusEnabled) {
                return 1;
            }
            BOOL ok = [service registerAndReturnError:&error];
            if (ok) {
                NSLog(@"[CherryHud] SMAppService successfully registered main app at login");
                return 1;
            } else {
                NSLog(@"[CherryHud] SMAppService register failed: %@", error);
            }
        } else {
            if (service.status != SMAppServiceStatusEnabled) {
                return 1;
            }
            BOOL ok = [service unregisterAndReturnError:&error];
            if (ok) {
                NSLog(@"[CherryHud] SMAppService successfully unregistered main app from login");
                return 1;
            } else {
                NSLog(@"[CherryHud] SMAppService unregister failed: %@", error);
            }
        }
    }
    return 0;
}

int FpsMonitor_GetLaunchAtLogin(void) {
    if (@available(macOS 13.0, *)) {
        SMAppService *service = [SMAppService mainAppService];
        return service.status == SMAppServiceStatusEnabled ? 1 : 0;
    }
    return 0;
}

int FpsMonitor_GetThermalState(void) {
    if (@available(macOS 10.10.3, *)) {
        return (int)[[NSProcessInfo processInfo] thermalState];
    }
    return 0; // Nominal
}



