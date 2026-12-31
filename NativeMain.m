#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/hidsystem/ev_keymap.h>

static NSString * const ToppingSliderDidCommitNotification = @"ToppingSliderDidCommit";

@interface CommitSlider : NSSlider
@end

@implementation CommitSlider
- (void)mouseDown:(NSEvent *)event {
    // NSSlider performs its full drag tracking inside mouseDown:. When this
    // call returns, the mouse interaction has ended.
    [super mouseDown:event];
    [[NSNotificationCenter defaultCenter] postNotificationName:ToppingSliderDidCommitNotification object:self];
}
@end

static const NSUInteger MaxPendingVolumeKeys = 4;
static const CGFloat VolumePopoverInset = 16;
static const AudioObjectPropertyAddress DefaultOutputAddress = {
    kAudioHardwarePropertyDefaultOutputDevice,
    kAudioObjectPropertyScopeGlobal,
    kAudioObjectPropertyElementMain
};
static NSString * const ToppingVolumeKeysEnabled = @"ToppingVolumeKeysEnabled";
static NSString * const ToppingVolumeKeyStep = @"ToppingVolumeKeyStep";

// Store the choices in half-decibel units. Zero means use the DAC's step.
static NSArray<NSNumber *> *VolumeKeyStepChoices(void) {
    return @[@0, @1, @2, @4, @6, @8, @10];
}

static NSInteger VolumeKeyStep(void) {
    NSNumber *step = [[NSUserDefaults standardUserDefaults] objectForKey:ToppingVolumeKeyStep];
    return step && [VolumeKeyStepChoices() containsObject:step] ? step.integerValue : 1;
}

static NSString *ApplicationName(void) {
    return [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?:
        @"Topping DX5 II Volume Control";
}

static NSString *VolumeKeyPermissionName(NSOperatingSystemVersion version) {
    if (version.majorVersion < 27) return @"Accessibility";
    if (version.majorVersion == 27 && version.minorVersion < 3) {
        return @"Device Control and Data Access";
    }
    return @"System & App Protection Override";
}

static BOOL DX5IIIsDefaultOutput(void) {
    AudioObjectID output = kAudioObjectUnknown;
    UInt32 size = sizeof(output);
    AudioObjectPropertyAddress address = DefaultOutputAddress;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL,
                                   &size, &output) != noErr) {
        return NO;
    }

    UInt32 transport;
    size = sizeof(transport);
    address.mSelector = kAudioDevicePropertyTransportType;
    if (AudioObjectGetPropertyData(output, &address, 0, NULL, &size, &transport) != noErr ||
        transport != kAudioDeviceTransportTypeUSB) {
        return NO;
    }

    CFStringRef name = NULL;
    size = sizeof(name);
    address.mSelector = kAudioObjectPropertyName;
    if (AudioObjectGetPropertyData(output, &address, 0, NULL, &size, &name) != noErr || !name) {
        return NO;
    }
    BOOL matches = CFEqual(name, CFSTR("DX5 II"));
    CFRelease(name);
    return matches;
}

static NSStackView *Stack(NSArray<NSView *> *views, NSUserInterfaceLayoutOrientation orientation,
                          NSLayoutAttribute alignment, CGFloat spacing) {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = orientation;
    stack.alignment = alignment;
    stack.spacing = spacing;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}

static void PinStack(NSStackView *stack, NSView *container, CGFloat inset) {
    [container addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:container.topAnchor constant:inset],
        [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:inset],
        [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-inset]
    ]];
}

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate> {
    CFMachPortRef _volumeKeyTap;
    CFRunLoopSourceRef _volumeKeySource;
}
@property(nonatomic, strong) NSMenu *statusMenu;
@property(nonatomic, strong) NSWindow *settingsWindow;
@property(nonatomic, strong) NSWindow *aboutWindow;
@property(nonatomic, strong) NSStackView *popoverStack;
@property(nonatomic, strong) NSTextField *connectionLabel;
@property(nonatomic, strong) NSButton *volumeKeysCheckbox;
@property(nonatomic) BOOL volumeKeyRequestPending;
@property(nonatomic, strong) NSMutableArray<NSString *> *pendingVolumeKeys;
@property(nonatomic, copy) AudioObjectPropertyListenerBlock outputListener;
- (CGEventRef)handleVolumeKeyEvent:(CGEventRef)event type:(CGEventType)type;
@property(nonatomic) NSStatusItem *statusItem;
@property(nonatomic) NSPopover *popover;
@property(nonatomic) NSTextField *volumeLabel;
@property(nonatomic) NSSlider *slider;
@property(nonatomic) NSButton *muteButton;
@property(nonatomic) dispatch_queue_t helperQueue;
@property(nonatomic) NSUInteger latestRequestID;
@end

static CGEventRef HandleVolumeKeyEvent(CGEventTapProxy proxy, CGEventType type,
                                       CGEventRef event, void *context) {
    return [(__bridge AppDelegate *)context handleVolumeKeyEvent:event type:type];
}

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.helperQueue = dispatch_queue_create("com.seangorman.topping-dx5ii.helper", DISPATCH_QUEUE_SERIAL);
    // Keep the anchor width fixed so changing speaker symbols does not move
    // the popover left or right.
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:24.0];
    NSStatusBarButton *statusButton = self.statusItem.button;
    NSMenu *contextMenu = [[NSMenu alloc] initWithTitle:ApplicationName()];
    NSString *aboutTitle = [NSString stringWithFormat:@"About %@", ApplicationName()];
    NSMenuItem *aboutItem = [[NSMenuItem alloc] initWithTitle:aboutTitle
                                                     action:@selector(showAbout:)
                                              keyEquivalent:@""];
    aboutItem.target = self;
    [contextMenu addItem:aboutItem];
    [contextMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Settings…"
                                                        action:@selector(showSettings:)
                                                 keyEquivalent:@","];
    settingsItem.target = self;
    [contextMenu addItem:settingsItem];
    [contextMenu addItem:[NSMenuItem separatorItem]];
    NSString *quitTitle = [NSString stringWithFormat:@"Quit %@", ApplicationName()];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:quitTitle action:@selector(quitClicked:) keyEquivalent:@""];
    quitItem.target = self;
    [contextMenu addItem:quitItem];
    self.statusMenu = contextMenu;
    self.statusMenu.delegate = self;
    [self updateStatusIconForVolume:-32.0 muted:NO];
    statusButton.target = self;
    statusButton.action = @selector(statusButtonClicked:);
    [statusButton sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    statusButton.toolTip = @"Topping DX5 II volume";

    [self buildVolumePopover];
    if ([[NSUserDefaults standardUserDefaults] boolForKey:ToppingVolumeKeysEnabled]) {
        [self startVolumeKeys];
    }
    [self readState];
}

- (void)buildVolumePopover {
    const CGFloat width = 312;
    const CGFloat inset = VolumePopoverInset;
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, 140)];

    NSTextField *title = [NSTextField labelWithString:@"Topping DX5 II"];
    title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    [title setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSImage *gear = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"Settings"];
    NSButton *settings = [NSButton buttonWithImage:gear target:self action:@selector(showSettings:)];
    settings.bezelStyle = NSBezelStyleAccessoryBarAction;
    settings.toolTip = @"Settings";
    [settings setAccessibilityLabel:@"Settings"];
    NSStackView *header = Stack(@[title, settings], NSUserInterfaceLayoutOrientationHorizontal,
                                NSLayoutAttributeCenterY, 12);
    header.distribution = NSStackViewDistributionFill;

    self.volumeLabel = [NSTextField labelWithString:@"— dB"];
    self.volumeLabel.font = [NSFont monospacedDigitSystemFontOfSize:26 weight:NSFontWeightSemibold];
    [self.volumeLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.muteButton = [NSButton buttonWithTitle:@"Mute" target:self action:@selector(muteClicked:)];
    self.muteButton.bezelStyle = NSBezelStyleRounded;
    [self.muteButton.widthAnchor constraintGreaterThanOrEqualToConstant:80].active = YES;
    NSStackView *level = Stack(@[self.volumeLabel, self.muteButton],
                               NSUserInterfaceLayoutOrientationHorizontal, NSLayoutAttributeCenterY, 12);
    level.distribution = NSStackViewDistributionFill;

    self.slider = [[CommitSlider alloc] initWithFrame:NSZeroRect];
    self.slider.minValue = -99;
    self.slider.maxValue = 0;
    self.slider.doubleValue = -32;
    self.slider.continuous = YES;
    self.slider.target = self;
    self.slider.action = @selector(sliderChanged:);
    [self.slider setAccessibilityLabel:@"Hardware volume"];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sliderCommitted:)
                                                 name:ToppingSliderDidCommitNotification
                                               object:self.slider];

    self.connectionLabel = [NSTextField wrappingLabelWithString:@""];
    self.connectionLabel.font = [NSFont systemFontOfSize:12];
    self.connectionLabel.textColor = NSColor.secondaryLabelColor;
    self.connectionLabel.preferredMaxLayoutWidth = width - 2 * inset;
    self.connectionLabel.hidden = YES;

    self.popoverStack = Stack(@[header, level, self.slider, self.connectionLabel],
                              NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, 10);
    PinStack(self.popoverStack, view, inset);
    for (NSView *row in self.popoverStack.arrangedSubviews) {
        [row.widthAnchor constraintEqualToAnchor:self.popoverStack.widthAnchor].active = YES;
    }
    self.slider.nextKeyView = self.muteButton;
    self.muteButton.nextKeyView = settings;
    settings.nextKeyView = self.slider;

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = view;
    self.popover = [[NSPopover alloc] init];
    self.popover.contentViewController = controller;
    self.popover.behavior = NSPopoverBehaviorTransient;
    self.popover.contentSize = NSMakeSize(width, NSHeight(view.frame));
    [self updateConnectionMessage:nil];
}

- (void)updateConnectionMessage:(NSString *)message {
    self.connectionLabel.stringValue = message ?: @"";
    self.connectionLabel.hidden = message.length == 0;
    if (message.length) self.volumeLabel.stringValue = @"— dB";
    NSView *view = self.popover.contentViewController.view;
    [view layoutSubtreeIfNeeded];
    NSSize size = NSMakeSize(self.popover.contentSize.width,
                             ceil(self.popoverStack.fittingSize.height) + 2 * VolumePopoverInset);
    view.frameSize = size;
    self.popover.contentSize = size;
    [view layoutSubtreeIfNeeded];
}

- (NSString *)helperPath {
    return [[NSBundle mainBundle] pathForResource:@"helper" ofType:@"py"];
}

- (NSString *)pythonPath {
    NSArray<NSString *> *candidates = @[
        @"/opt/homebrew/opt/python@3.12/bin/python3.12",
        @"/usr/local/opt/python@3.12/bin/python3.12"
    ];
    NSFileManager *files = [NSFileManager defaultManager];
    for (NSString *candidate in candidates) {
        if ([files isExecutableFileAtPath:candidate]) return candidate;
    }
    return candidates.firstObject;
}

- (void)statusButtonClicked:(NSStatusBarButton *)sender {
    if (NSApp.currentEvent.type == NSEventTypeRightMouseUp) {
        [self.popover close];
        // Let AppKit track the status menu after the right button has been released.
        self.statusItem.menu = self.statusMenu;
        [sender performClick:nil];
        return;
    }
    [self togglePopover:sender];
}

- (void)menuDidClose:(NSMenu *)menu {
    if (menu == self.statusMenu) self.statusItem.menu = nil;
}

- (void)togglePopover:(id)sender {
    if (self.popover.isShown) {
        [self.popover performClose:sender];
    } else {
        [self readState];
        [self.popover showRelativeToRect:self.statusItem.button.bounds ofView:self.statusItem.button preferredEdge:NSMinYEdge];
    }
}

- (void)sliderChanged:(NSSlider *)sender {
    double snapped = round(sender.doubleValue * 2.0) / 2.0;
    sender.doubleValue = snapped;
    self.volumeLabel.stringValue = [NSString stringWithFormat:@"%.1f dB", snapped];
    [self updateStatusIconForVolume:snapped muted:NO];
}

- (void)sliderCommitted:(NSNotification *)notification {
    NSSlider *sender = notification.object;
    double snapped = round(sender.doubleValue * 2.0) / 2.0;
    sender.doubleValue = snapped;
    [self runHelper:@[@"set-volume", [NSString stringWithFormat:@"%.2f", snapped]] completion:nil];
}

- (void)updateStatusIconForVolume:(double)volume muted:(BOOL)muted {
    BOOL isMuted = muted || volume <= -99.0;
    NSInteger waves = MAX(1, MIN(3, (NSInteger)ceil((volume + 99.0) / 33.0)));
    NSString *symbol = isMuted ? @"speaker.slash.fill" :
        [NSString stringWithFormat:@"speaker.wave.%ld.fill", (long)waves];
    NSString *label = isMuted ? @"Topping DX5 II, muted" : @"Topping DX5 II volume";
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    image.template = YES;
    self.statusItem.button.image = image;
    [self.statusItem.button setAccessibilityLabel:label];
}

- (void)muteClicked:(id)sender {
    BOOL muted = [self.muteButton.title isEqualToString:@"Unmute"];
    NSString *current = [NSString stringWithFormat:@"%.2f", self.slider.doubleValue];
    [self runHelper:@[@"set-mute", muted ? @"0" : @"1", current] completion:nil];
}

- (void)readState {
    [self runHelper:@[@"read"] completion:nil];
}

- (void)showSettings:(id)sender {
    if (!self.settingsWindow) {
        NSRect frame = NSMakeRect(0, 0, 440, 184);
        self.settingsWindow = [[NSWindow alloc] initWithContentRect:frame
                                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                            backing:NSBackingStoreBuffered
                                                              defer:NO];
        self.settingsWindow.title = [NSString stringWithFormat:@"%@ Settings", ApplicationName()];
        self.settingsWindow.releasedWhenClosed = NO;

        NSTextField *heading = [NSTextField labelWithString:@"System Volume"];
        heading.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
        self.volumeKeysCheckbox = [NSButton checkboxWithTitle:@"Use Keyboard Volume Keys"
                                                       target:self
                                                       action:@selector(toggleVolumeKeys:)];
        self.volumeKeysCheckbox.state = _volumeKeyTap ? NSControlStateValueOn : NSControlStateValueOff;

        NSTextField *label = [NSTextField labelWithString:@"Volume change per tap"];
        NSPopUpButton *choices = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        for (NSNumber *step in VolumeKeyStepChoices()) {
            NSString *title = step.integerValue == 0 ? @"Device step" :
                [NSString localizedStringWithFormat:@"%g dB", step.doubleValue / 2.0];
            [choices addItemWithTitle:title];
            choices.lastItem.tag = step.integerValue;
        }
        [choices selectItemWithTag:VolumeKeyStep()];
        [choices setAccessibilityLabel:label.stringValue];
        choices.target = self;
        choices.action = @selector(volumeKeyStepChanged:);
        [choices.widthAnchor constraintGreaterThanOrEqualToConstant:126].active = YES;
        NSStackView *stepRow = Stack(@[label, choices], NSUserInterfaceLayoutOrientationHorizontal,
                                     NSLayoutAttributeFirstBaseline, 12);

        NSTextField *note = [NSTextField wrappingLabelWithString:
            @"If the DAC is set to 1 dB increments, 0.5 dB per tap uses 1 dB."];
        note.font = [NSFont systemFontOfSize:12];
        note.textColor = NSColor.secondaryLabelColor;
        note.preferredMaxLayoutWidth = 392;

        NSStackView *form = Stack(@[heading, self.volumeKeysCheckbox, stepRow, note],
                                  NSUserInterfaceLayoutOrientationVertical, NSLayoutAttributeLeading, 14);
        PinStack(form, self.settingsWindow.contentView, 24);
        self.volumeKeysCheckbox.nextKeyView = choices;
        choices.nextKeyView = self.volumeKeysCheckbox;

        self.settingsWindow.initialFirstResponder = self.volumeKeysCheckbox;
        [self.settingsWindow center];
    }
    [NSApp activate];
    [self.settingsWindow makeKeyAndOrderFront:sender];
}

- (void)showAbout:(id)sender {
    if (!self.aboutWindow) {
        self.aboutWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 452, 352)
                                                      styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                        backing:NSBackingStoreBuffered defer:NO];
        self.aboutWindow.title = [NSString stringWithFormat:@"About %@", ApplicationName()];
        self.aboutWindow.releasedWhenClosed = NO;

        NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [icon setAccessibilityElement:NO];
        [icon.widthAnchor constraintEqualToConstant:60].active = YES;
        [icon.heightAnchor constraintEqualToConstant:60].active = YES;
        NSTextField *title = [NSTextField labelWithString:ApplicationName()];
        title.font = [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
        NSTextField *hardware = [NSTextField labelWithString:@"For Topping DX5 II"];
        hardware.textColor = NSColor.secondaryLabelColor;
        NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        NSString *projectLine = version.length ?
            [NSString stringWithFormat:@"Version %@ · sgorman71", version] : @"sgorman71";
        NSTextField *project = [NSTextField labelWithString:projectLine];
        project.textColor = NSColor.secondaryLabelColor;
        NSStackView *identity = Stack(@[icon, title, hardware, project], NSUserInterfaceLayoutOrientationVertical,
                                      NSLayoutAttributeCenterX, 5);

        NSButton *github = [NSButton buttonWithTitle:@"GitHub Project" target:self action:@selector(openProjectLink:)];
        github.identifier = @"https://github.com/sgorman71/topping-dx5ii";
        NSButton *readme = [NSButton buttonWithTitle:@"README" target:self action:@selector(openProjectLink:)];
        readme.identifier = @"https://github.com/sgorman71/topping-dx5ii/blob/main/README.md";
        NSStackView *links = Stack(@[github, readme], NSUserInterfaceLayoutOrientationHorizontal,
                                   NSLayoutAttributeFirstBaseline, 8);

        NSTextField *heading = [NSTextField labelWithString:@"Third-Party Credits"];
        heading.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        NSTextField *credits = [NSTextField wrappingLabelWithString:
            @"toppingctl by George Courtsunis\npyhidapi by Austin Morton\ncython-hidapi and HIDAPI contributors"];
        credits.alignment = NSTextAlignmentCenter;
        credits.textColor = NSColor.secondaryLabelColor;
        credits.preferredMaxLayoutWidth = 360;
        NSButton *notices = [NSButton buttonWithTitle:@"Open License Notices"
                                              target:self action:@selector(openLicenseNotices:)];
        NSStackView *creditGroup = Stack(@[heading, credits, notices], NSUserInterfaceLayoutOrientationVertical,
                                         NSLayoutAttributeCenterX, 8);
        NSStackView *about = Stack(@[identity, links, creditGroup], NSUserInterfaceLayoutOrientationVertical,
                                   NSLayoutAttributeCenterX, 16);
        PinStack(about, self.aboutWindow.contentView, 24);
        self.aboutWindow.initialFirstResponder = github;
        github.nextKeyView = readme;
        readme.nextKeyView = notices;
        notices.nextKeyView = github;
        [self.aboutWindow center];
    }
    [NSApp activate];
    [self.aboutWindow makeKeyAndOrderFront:sender];
}

- (void)openProjectLink:(NSButton *)sender {
    NSURL *url = [NSURL URLWithString:sender.identifier];
    [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)openLicenseNotices:(id)sender {
    NSURL *folder = [[[NSBundle mainBundle] resourceURL] URLByAppendingPathComponent:@"Licenses" isDirectory:YES];
    [[NSWorkspace sharedWorkspace] openURL:folder];
}

- (void)volumeKeyStepChanged:(NSPopUpButton *)sender {
    [[NSUserDefaults standardUserDefaults] setInteger:sender.selectedTag forKey:ToppingVolumeKeyStep];
    [self.pendingVolumeKeys removeAllObjects];
}

- (BOOL)startVolumeKeys {
    _volumeKeyTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
                                    kCGEventTapOptionDefault,
                                    CGEventMaskBit(NSEventTypeSystemDefined),
                                    HandleVolumeKeyEvent, (__bridge void *)self);
    if (!_volumeKeyTap) return NO;

    _volumeKeySource = CFMachPortCreateRunLoopSource(NULL, _volumeKeyTap, 0);
    if (!_volumeKeySource) {
        [self stopVolumeKeys];
        return NO;
    }
    self.pendingVolumeKeys = [NSMutableArray array];
    __weak AppDelegate *weakSelf = self;
    AudioObjectPropertyListenerBlock listener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
        [weakSelf.pendingVolumeKeys removeAllObjects];
    };
    if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &DefaultOutputAddress,
                                            dispatch_get_main_queue(), listener) != noErr) {
        [self stopVolumeKeys];
        return NO;
    }
    self.outputListener = listener;
    CFRunLoopAddSource(CFRunLoopGetMain(), _volumeKeySource, kCFRunLoopCommonModes);
    self.volumeKeysCheckbox.state = NSControlStateValueOn;
    return YES;
}

- (void)stopVolumeKeys {
    [self.pendingVolumeKeys removeAllObjects];
    if (self.outputListener) {
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &DefaultOutputAddress,
                                               dispatch_get_main_queue(), self.outputListener);
        self.outputListener = nil;
    }
    if (_volumeKeySource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _volumeKeySource, kCFRunLoopCommonModes);
        CFRelease(_volumeKeySource);
        _volumeKeySource = NULL;
    }
    if (_volumeKeyTap) {
        CFMachPortInvalidate(_volumeKeyTap);
        CFRelease(_volumeKeyTap);
        _volumeKeyTap = NULL;
    }
    self.volumeKeysCheckbox.state = NSControlStateValueOff;
}

- (void)toggleVolumeKeys:(id)sender {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (_volumeKeyTap) {
        [self stopVolumeKeys];
        [defaults setBool:NO forKey:ToppingVolumeKeysEnabled];
        return;
    }
    if ([self startVolumeKeys]) {
        [defaults setBool:YES forKey:ToppingVolumeKeysEnabled];
        return;
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Keyboard volume control is unavailable";
    self.volumeKeysCheckbox.state = NSControlStateValueOff;
    NSString *permission = VolumeKeyPermissionName(NSProcessInfo.processInfo.operatingSystemVersion);
    alert.informativeText = [NSString stringWithFormat:
        @"Allow %@ under Privacy & Security → %@. Then quit and relaunch the app and try again.",
        ApplicationName(), permission];
    [alert addButtonWithTitle:@"Open Privacy & Security"];
    [alert addButtonWithTitle:@"Close"];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        NSURL *settings = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"];
        [[NSWorkspace sharedWorkspace] openURL:settings];
    }
}

- (CGEventRef)handleVolumeKeyEvent:(CGEventRef)event type:(CGEventType)type {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        CGEventTapEnable(_volumeKeyTap, true);
        return event;
    }

    NSEvent *key = [NSEvent eventWithCGEvent:event];
    if (key.type != NSEventTypeSystemDefined || key.subtype != NX_SUBTYPE_AUX_CONTROL_BUTTONS) {
        return event;
    }

    NSUInteger data = (NSUInteger)key.data1;
    NSUInteger keyCode = (data >> 16) & 0xffff;
    if ((keyCode != NX_KEYTYPE_SOUND_DOWN && keyCode != NX_KEYTYPE_SOUND_UP) ||
        !DX5IIIsDefaultOutput()) {
        return event;
    }

    // Queue physical presses only. Holding the key must not build up volume changes.
    BOOL keyDown = ((data >> 8) & 0xff) == 0x0a;
    BOOL repeat = (data & 1) != 0;
    if (keyDown && !repeat && self.pendingVolumeKeys.count < MaxPendingVolumeKeys) {
        NSString *direction = keyCode == NX_KEYTYPE_SOUND_UP ? @"up" : @"down";
        [self.pendingVolumeKeys addObject:direction];
        [self flushVolumeKeys];
    }
    return NULL;
}

- (void)flushVolumeKeys {
    if (self.volumeKeyRequestPending || self.pendingVolumeKeys.count == 0) return;
    if (!_volumeKeyTap || !DX5IIIsDefaultOutput()) {
        [self.pendingVolumeKeys removeAllObjects];
        return;
    }

    NSInteger step = VolumeKeyStep();
    NSUInteger count = self.pendingVolumeKeys.count;
    if (step > 2) {
        // Larger upward taps must each have their own hardware read and write.
        NSUInteger nextUp = [self.pendingVolumeKeys indexOfObject:@"up"];
        if (nextUp != NSNotFound) count = MAX(1, nextUp);
    }
    NSRange batch = NSMakeRange(0, count);
    NSMutableArray<NSString *> *arguments = [NSMutableArray arrayWithObject:@"step-volume"];
    if (step) {
        // Helper arguments always use a period as the decimal separator.
        NSString *decibels = step == 1 ? @"0.5" : [NSString stringWithFormat:@"%ld", (long)(step / 2)];
        [arguments addObjectsFromArray:@[@"--db-per-tap", decibels]];
    }
    [arguments addObjectsFromArray:[self.pendingVolumeKeys subarrayWithRange:batch]];
    [self.pendingVolumeKeys removeObjectsInRange:batch];
    self.volumeKeyRequestPending = YES;
    [self runHelper:arguments completion:^(NSDictionary *state) {
        self.volumeKeyRequestPending = NO;
        if (!state) [self.pendingVolumeKeys removeAllObjects];
        [self flushVolumeKeys];
    }];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self stopVolumeKeys];
}

- (void)quitClicked:(id)sender {
    // Let menu tracking finish before tearing down the application.
    [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
}

- (void)runHelper:(NSArray<NSString *> *)arguments completion:(void (^)(NSDictionary *state))completion {
    NSUInteger requestID = ++self.latestRequestID;
    dispatch_async(self.helperQueue, ^{
        if ([arguments.firstObject isEqualToString:@"step-volume"] && !DX5IIIsDefaultOutput()) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil);
            });
            return;
        }
        NSTask *task = [[NSTask alloc] init];
        NSPipe *output = [NSPipe pipe];
        NSPipe *errors = [NSPipe pipe];
        task.executableURL = [NSURL fileURLWithPath:[self pythonPath]];
        task.arguments = @[[self helperPath]];
        task.arguments = [task.arguments arrayByAddingObjectsFromArray:arguments];
        NSMutableDictionary *environment = [[[NSProcessInfo processInfo] environment] mutableCopy];
        environment[@"PYTHONPATH"] = [[NSBundle mainBundle] pathForResource:@"pythonlib" ofType:nil];
        task.environment = environment;
        task.standardOutput = output;
        task.standardError = errors;
        @try {
            NSError *launchError = nil;
            if (![task launchAndReturnError:&launchError]) {
                @throw [NSException exceptionWithName:@"Topping" reason:launchError.localizedDescription userInfo:nil];
            }
            [task waitUntilExit];
            if (task.terminationStatus != 0) {
                NSData *errorData = [[errors fileHandleForReading] readDataToEndOfFile];
                NSString *reason = [[NSString alloc] initWithData:errorData encoding:NSUTF8StringEncoding];
                @throw [NSException exceptionWithName:@"Topping" reason:reason.length ? reason : @"helper failed" userInfo:nil];
            }
            NSData *data = [[output fileHandleForReading] readDataToEndOfFile];
            NSDictionary *state = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                // A rapid sequence of actions can leave older helpers queued.
                // Never let an older response overwrite the latest UI state.
                if (requestID == self.latestRequestID) [self applyState:state];
                if (completion) completion(state);
            });
        } @catch (NSException *exception) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil);
                if (requestID != self.latestRequestID) return;
                NSString *reason = exception.reason ?: @"unknown";
                if ([reason containsString:@"not permitted"] || [reason containsString:@"E00002E2"]) {
                    [self updateConnectionMessage:@"macOS denied USB access. Allow Input Monitoring for this app."];
                } else if ([reason containsString:@"no settings records"] || [reason containsString:@"timeout"]) {
                    [self updateConnectionMessage:@"No response from DX5 II. Close Topping Home and retry."];
                } else {
                    [self updateConnectionMessage:@"Couldn’t control the DX5 II. See the menu-bar icon’s tooltip for details."];
                }
                self.statusItem.button.toolTip = exception.reason ?: @"Topping helper failed";
            });
        }
    });
}

- (void)applyState:(NSDictionary *)state {
    if (!state) return;
    double volume = [state[@"volume"] doubleValue];
    BOOL muted = [state[@"muted"] boolValue];
    self.slider.doubleValue = volume;
    [self updateConnectionMessage:nil];
    self.volumeLabel.stringValue = [NSString stringWithFormat:@"%.1f dB", volume];
    self.muteButton.title = muted ? @"Unmute" : @"Mute";
    [self updateStatusIconForVolume:volume muted:muted];
    self.statusItem.button.toolTip = [NSString stringWithFormat:@"Topping DX5 II: %.1f dB", volume];
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
        pid_t currentPID = NSProcessInfo.processInfo.processIdentifier;
        for (NSRunningApplication *running in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
            if (running.processIdentifier != currentPID) {
                [running activateWithOptions:NSApplicationActivateIgnoringOtherApps];
                return 0;
            }
        }
        NSApplication *app = [NSApplication sharedApplication];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}

