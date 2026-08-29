#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <stdlib.h>

static NSDictionary<NSString *, NSString *> *XZHTranslations;
static NSSet<NSString *> *XZHTranslatedValues;
static NSSet<NSString *> *XZHScopedTextKeys;
static NSSet<NSString *> *XZHScopedTextImages;
static NSSet<NSString *> *XZHScopedAttributedSubstringKeys;
static NSMutableSet<NSString *> *XZHHits;
static NSMutableSet<NSString *> *XZHUnmatched;
static NSMutableSet<NSString *> *XZHBundleLookups;
static NSString *XZHHitsPath;
static NSString *XZHUnmatchedPath;
static NSString *XZHBundleLookupPath;
static NSString *XZHRuntimeMarkerPath;
static BOOL XZHProbeMode;
static BOOL XZHDidInstallHooks;
static BOOL XZHVisibleScanScheduled;
static IMP XZHOriginalKeyBindingItemTitle;
static IMP XZHOriginalKeyBindingTitle;
static IMP XZHOriginalKeyBindingDisplayTitle;
static uintptr_t XZHSettingsPlainLabelStart;
static uintptr_t XZHSettingsPlainLabelEnd;
static NSString *XZHSettingsPanelImage;

static void XZHScheduleVisibleInterfaceTranslation(void);

static void XZHAppend(NSString *path, NSString *line) {
    if (!path || !line) return;
    @synchronized ([NSFileHandle class]) {
        NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
        [handle writeData:data];
        [handle closeFile];
    }
}

static BOOL XZHSafeUnmatched(NSString *text) {
    if (!text || text.length < 2 || text.length > 120) return NO;
    if ([text rangeOfString:@"\n"].location != NSNotFound) return NO;
    if ([text rangeOfString:@"/"].location != NSNotFound) return NO;
    if ([text rangeOfString:@"@"].location != NSNotFound) return NO;
    if ([text rangeOfString:@"{"].location != NSNotFound) return NO;
    if ([text rangeOfString:@"}"].location != NSNotFound) return NO;
    if ([text rangeOfString:@"="].location != NSNotFound) return NO;
    if ([text rangeOfString:@"\t"].location != NSNotFound) return NO;
    NSCharacterSet *asciiLetters = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"];
    return [text rangeOfCharacterFromSet:asciiLetters].location != NSNotFound;
}

static NSString *XZHTranslate(NSString *text, NSString *source) {
    if (!text) return text;
    NSString *translated = XZHTranslations[text];
    if (translated) {
        NSString *identity = [NSString stringWithFormat:@"%@\t%@", source, text];
        BOOL shouldAppend = NO;
        @synchronized (XZHHits) {
            if (![XZHHits containsObject:identity]) {
                [XZHHits addObject:identity];
                shouldAppend = YES;
            }
        }
        if (shouldAppend) XZHAppend(XZHHitsPath, identity);
        return translated;
    }
    if ([XZHTranslatedValues containsObject:text]) return text;
    if (!XZHProbeMode && XZHSafeUnmatched(text)) {
        @synchronized (XZHUnmatched) {
            if (![XZHUnmatched containsObject:text]) {
                [XZHUnmatched addObject:text];
                XZHAppend(XZHUnmatchedPath, text);
            }
        }
    }
    return text;
}

static NSString *XZHTranslateMenuText(NSString *text, NSString *source) {
    NSString *translated = XZHTranslate(text, source);
    if (![translated isEqualToString:text] || text.length == 0) return translated;

    NSDictionary<NSString *, NSString *> *suffixes = @{
        @" using Tab": @"（使用标签页）",
        @" in Next Editor Pane": @"（在下一个编辑器面板中）",
    };
    for (NSString *suffix in suffixes) {
        if (![text hasSuffix:suffix] || text.length <= suffix.length) continue;
        NSString *base = [text substringToIndex:text.length - suffix.length];
        NSString *localizedBase = XZHTranslate(base, @"menu-structural-base");
        return [localizedBase stringByAppendingString:suffixes[suffix]];
    }
    if ([text hasPrefix:@"Close “"] && [text hasSuffix:@"”"]) {
        return [@"关闭" stringByAppendingString:[text substringFromIndex:6]];
    }
    if ([text hasPrefix:@"Bookmark “"] && [text hasSuffix:@"”"]) {
        NSString *target = [text substringFromIndex:9];
        return [NSString stringWithFormat:@"为%@添加书签", target];
    }
    if ([text hasPrefix:@"Bookmark “"] &&
        [text rangeOfString:@"” - "].location != NSNotFound) {
        NSString *detail = [text stringByReplacingOccurrencesOfString:@" Package Dependencies"
                                                            withString:@" 软件包依赖项"];
        return [@"添加书签：" stringByAppendingString:[detail substringFromIndex:9]];
    }
    if ([text rangeOfString:@"(mismatched platform)"].location != NSNotFound) {
        return [text stringByReplacingOccurrencesOfString:@"(mismatched platform)"
                                                withString:@"（平台不匹配）"];
    }
    NSDictionary<NSString *, NSString *> *actionSuffixes = @{
        @" Extending Selection": @"并扩展选择",
        @" without Extra Action": @"（不执行额外操作）",
        @" Preserving Whitespaces": @"（保留空白）",
    };
    for (NSString *suffix in actionSuffixes) {
        if (![text hasSuffix:suffix] || text.length <= suffix.length) continue;
        NSString *base = [text substringToIndex:text.length - suffix.length];
        NSString *localizedBase = XZHTranslate(base, @"menu-action-base");
        if (![localizedBase isEqualToString:base]) {
            return [localizedBase stringByAppendingString:actionSuffixes[suffix]];
        }
    }
    return text;
}

NSString *XZHTranslateSwiftUILiteral(NSString *value) {
    return XZHTranslate(value, @"swiftui-literal");
}

static BOOL XZHBacktraceContainsImage(NSSet<NSString *> *allowedImages) {
    if (allowedImages.count == 0) return NO;
    void *frames[20];
    int count = backtrace(frames, 20);
    for (int index = 0; index < count; index++) {
        Dl_info info = {0};
        if (!dladdr(frames[index], &info) || !info.dli_fname) continue;
        NSString *image = [[NSString stringWithUTF8String:info.dli_fname]
            stringByResolvingSymlinksInPath];
        if ([allowedImages containsObject:image]) return YES;
    }
    return NO;
}

NSString *XZHTranslateScopedText(NSString *value) {
    if (!value || ![XZHScopedTextKeys containsObject:value]) return value;
    if (!XZHBacktraceContainsImage(XZHScopedTextImages)) return value;
    return XZHTranslate(value, @"scoped-text");
}

NSArray<NSDictionary<NSString *, id> *> *XZHScopedAttributedReplacements(NSString *value) {
    if (!value || XZHScopedAttributedSubstringKeys.count == 0 ||
        !XZHBacktraceContainsImage(XZHScopedTextImages)) return @[];
    NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
    NSMutableIndexSet *occupied = [NSMutableIndexSet indexSet];
    NSArray<NSString *> *keys = [XZHScopedAttributedSubstringKeys.allObjects
        sortedArrayUsingComparator:^NSComparisonResult(NSString *left, NSString *right) {
            if (left.length > right.length) return NSOrderedAscending;
            if (left.length < right.length) return NSOrderedDescending;
            return [left compare:right];
        }];
    for (NSString *key in keys) {
        NSString *translated = XZHTranslations[key];
        if (!translated) continue;
        NSRange search = NSMakeRange(0, value.length);
        while (search.length > 0) {
            NSRange match = [value rangeOfString:key options:0 range:search];
            if (match.location == NSNotFound) break;
            if (![occupied intersectsIndexesInRange:match]) {
                [occupied addIndexesInRange:match];
                [results addObject:@{
                    @"location": @(match.location), @"length": @(match.length),
                    @"replacement": XZHTranslate(key, @"scoped-attributed-substring"),
                }];
            }
            NSUInteger next = NSMaxRange(match);
            if (next >= value.length) break;
            search = NSMakeRange(next, value.length - next);
        }
    }
    return [results sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *left,
                                                                     NSDictionary *right) {
        return [right[@"location"] compare:left[@"location"]];
    }];
}

NSString *XZHTranslateSettingsSidebarText(NSString *value) {
    if (!value) return value;
    static NSSet<NSString *> *titles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titles = [NSSet setWithArray:@[
            @"General", @"Appearance", @"Behaviors", @"Navigation",
            @"Editing", @"Shortcuts", @"Components", @"Locations",
        ]];
    });
    if (![titles containsObject:value] ||
        XZHSettingsPlainLabelStart >= XZHSettingsPlainLabelEnd ||
        XZHSettingsPanelImage.length == 0) return value;

    void *frames[16];
    int count = backtrace(frames, 16);
    for (int index = 0; index < count; index++) {
        Dl_info info = {0};
        if (!dladdr(frames[index], &info) || !info.dli_fname || !info.dli_fbase) continue;
        NSString *image = [[NSString stringWithUTF8String:info.dli_fname]
            stringByResolvingSymlinksInPath];
        if (![image isEqualToString:XZHSettingsPanelImage]) continue;
        uintptr_t offset = (uintptr_t)frames[index] - (uintptr_t)info.dli_fbase;
        if (offset >= XZHSettingsPlainLabelStart && offset < XZHSettingsPlainLabelEnd) {
            return XZHTranslate(value, @"settings-sidebar");
        }
    }
    return value;
}

static void XZHLogBundleLookup(NSBundle *bundle, NSString *key,
                               NSString *tableName, NSString *result) {
    if (!XZHBundleLookupPath || !XZHSafeUnmatched(key)) return;
    NSString *path = [bundle.bundlePath stringByResolvingSymlinksInPath] ?: @"";
    NSString *mainPath = [NSBundle.mainBundle.bundlePath stringByResolvingSymlinksInPath] ?: @"";
    NSString *contentsPath = [mainPath stringByAppendingPathComponent:@"Contents"];
    BOOL isMain = [path isEqualToString:mainPath];
    BOOL isInsideContents = [path hasPrefix:[contentsPath stringByAppendingString:@"/"]];
    if (!isMain && !isInsideContents) return;
    NSString *bundleID = bundle.bundleIdentifier ?: path.lastPathComponent ?: @"unknown";
    NSString *table = tableName.length ? tableName : @"Localizable";
    NSString *resolved = XZHSafeUnmatched(result) ? result : @"-";
    NSString *identity = [NSString stringWithFormat:@"%@\t%@\t%@\t%@",
                          bundleID, table, key, resolved];
    @synchronized (XZHBundleLookups) {
        if ([XZHBundleLookups containsObject:identity]) return;
        [XZHBundleLookups addObject:identity];
    }
    XZHAppend(XZHBundleLookupPath,
              [NSString stringWithFormat:@"bundle\t%@", identity]);
}

static NSAttributedString *XZHTranslateAttributed(NSAttributedString *value,
                                                   NSString *source) {
    if (!value || value.length == 0) return value;
    NSString *translated = XZHTranslate(value.string, source);
    if (!translated || [translated isEqualToString:value.string]) return value;
    NSMutableAttributedString *output = [value mutableCopy];
    [output replaceCharactersInRange:NSMakeRange(0, output.length) withString:translated];
    return output;
}

static void XZHSwizzle(Class cls, SEL original, SEL replacement) {
    Method first = class_getInstanceMethod(cls, original);
    Method second = class_getInstanceMethod(cls, replacement);
    if (first && second) method_exchangeImplementations(first, second);
}

static NSString *XZHKeyBindingItemTitle(id object, SEL selector) {
    NSString *(*original)(id, SEL) = (void *)XZHOriginalKeyBindingItemTitle;
    return XZHTranslate(original(object, selector), @"key-binding-item-title");
}

static NSString *XZHKeyBindingTitle(id object, SEL selector) {
    NSString *(*original)(id, SEL) = (void *)XZHOriginalKeyBindingTitle;
    return XZHTranslate(original(object, selector), @"key-binding-title");
}

static NSString *XZHKeyBindingDisplayTitle(id object, SEL selector) {
    NSString *(*original)(id, SEL) = (void *)XZHOriginalKeyBindingDisplayTitle;
    return XZHTranslate(original(object, selector), @"key-binding-display-title");
}

static void XZHInstallExactPrivateGetter(Class cls, SEL selector,
                                         IMP replacement, IMP *original) {
    if (!cls || *original) return;
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    *original = method_getImplementation(method);
    method_setImplementation(method, replacement);
}

static void XZHInstallLoadedPrivateModelHooks(void) {
    XZHInstallExactPrivateGetter(NSClassFromString(@"IDEKeyBindingItem"),
        @selector(title), (IMP)XZHKeyBindingItemTitle, &XZHOriginalKeyBindingItemTitle);
    XZHInstallExactPrivateGetter(NSClassFromString(@"IDEKeyBinding"),
        @selector(title), (IMP)XZHKeyBindingTitle, &XZHOriginalKeyBindingTitle);
    XZHInstallExactPrivateGetter(NSClassFromString(@"IDEKeyBinding"),
        @selector(displayTitle), (IMP)XZHKeyBindingDisplayTitle, &XZHOriginalKeyBindingDisplayTitle);
}

static NSInteger XZHTranslateMenu(NSMenu *menu) {
    if (!menu) return 0;
    NSInteger changed = 0;
    NSString *menuTitle = XZHTranslate(menu.title, @"menu-container");
    if (menuTitle && ![menuTitle isEqualToString:menu.title]) {
        menu.title = menuTitle;
        changed++;
    }
    for (NSMenuItem *item in menu.itemArray) {
        NSString *translated = XZHTranslateMenuText(item.title, @"menu-existing");
        if (translated && ![translated isEqualToString:item.title]) {
            item.title = translated;
            changed++;
        }
        changed += XZHTranslateMenu(item.submenu);
    }
    return changed;
}

static BOOL XZHViewIsInsideNamedAncestor(NSView *view, NSString *needle) {
    for (NSView *current = view; current; current = current.superview) {
        NSArray<NSString *> *names = @[
            (NSString *)current.identifier ?: @"",
            current.accessibilityIdentifier ?: @"",
            current.accessibilityLabel ?: @"",
        ];
        for (NSString *name in names) {
            if ([name rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL XZHFieldIsBeingEdited(NSTextField *field) {
    if (!field.window) return NO;
    id editor = [field.window fieldEditor:NO forObject:field];
    return editor && field.window.firstResponder == editor;
}

// Xcode exposes build-setting row labels as editable NSTextFields even though
// they are acting as labels until the user starts an edit. Translate only exact
// reviewed catalog keys in that outline and never touch the active field editor.
static NSString *XZHTranslateBuildSettingField(NSTextField *field,
                                                NSString *value,
                                                NSString *source) {
    if (!value || XZHFieldIsBeingEdited(field) ||
        !XZHViewIsInsideNamedAncestor(field, @"Build Settings Outline")) return value;
    NSUInteger prefixLength = 0;
    while (prefixLength < value.length &&
           [[NSCharacterSet controlCharacterSet] characterIsMember:
               [value characterAtIndex:prefixLength]]) prefixLength++;
    NSString *prefix = [value substringToIndex:prefixLength];
    NSString *body = [value substringFromIndex:prefixLength];
    if (!XZHTranslations[body]) return value;
    return [prefix stringByAppendingString:XZHTranslate(body, source)];
}

static void XZHTranslateView(NSView *view, BOOL allowSelectableLabels) {
    if ([view isKindOfClass:[NSButton class]]) {
        NSButton *button = (NSButton *)view;
        NSAttributedString *attributed = button.attributedTitle;
        if (attributed.length > 0) {
            NSAttributedString *translated = XZHTranslateAttributed(attributed, @"button-attributed-existing");
            if (translated != attributed) button.attributedTitle = translated;
        } else {
            NSString *translated = XZHTranslate(button.title, @"button-existing");
            if (![translated isEqualToString:button.title]) button.title = translated;
        }
    } else if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        if (field.editable) {
            NSString *translated = XZHTranslateBuildSettingField(
                field, field.stringValue, @"build-setting-existing");
            if (![translated isEqualToString:field.stringValue]) field.stringValue = translated;
        } else if (!field.selectable || allowSelectableLabels) {
            NSAttributedString *attributed = field.attributedStringValue;
            if (attributed.length > 0) {
                NSAttributedString *translated = XZHTranslateAttributed(attributed, @"label-attributed-existing");
                if (translated != attributed) field.attributedStringValue = translated;
            } else {
                NSString *translated = XZHTranslate(field.stringValue, @"label-existing");
                if (![translated isEqualToString:field.stringValue]) field.stringValue = translated;
            }
        }
        if (field.placeholderAttributedString.length > 0) {
            field.placeholderAttributedString = XZHTranslateAttributed(
                field.placeholderAttributedString, @"placeholder-attributed-existing");
        } else if (field.placeholderString.length > 0) {
            field.placeholderString = XZHTranslate(field.placeholderString, @"placeholder-existing");
        }
    } else if ([view isKindOfClass:[NSSegmentedControl class]]) {
        NSSegmentedControl *control = (NSSegmentedControl *)view;
        for (NSInteger index = 0; index < control.segmentCount; index++) {
            [control setLabel:XZHTranslate([control labelForSegment:index], @"segment-existing")
                   forSegment:index];
        }
    } else if ([view isKindOfClass:[NSTabView class]]) {
        NSTabView *tabView = (NSTabView *)view;
        for (NSTabViewItem *item in tabView.tabViewItems) {
            item.label = XZHTranslate(item.label, @"tab-existing");
        }
    } else if ([view isKindOfClass:[NSTableView class]]) {
        NSTableView *table = (NSTableView *)view;
        for (NSTableColumn *column in table.tableColumns) {
            column.title = XZHTranslate(column.title, @"table-column-existing");
        }
    }
    for (NSView *child in view.subviews) XZHTranslateView(child, allowSelectableLabels);
}

static BOOL XZHAllowsSelectableStaticLabels(NSWindow *window) {
    NSArray<NSString *> *identifiers = @[
        (NSString *)window.identifier ?: @"",
        window.accessibilityIdentifier ?: @"",
        (NSString *)window.contentView.identifier ?: @"",
        window.contentView.accessibilityIdentifier ?: @"",
    ];
    for (NSString *identifier in identifiers) {
        if ([identifier rangeOfString:@"TemplateChooserAssistant"].location != NSNotFound) {
            return YES;
        }
        if ([identifier rangeOfString:@"Xcode.WorkspaceWindow"].location != NSNotFound) {
            return YES;
        }
    }
    static NSSet<NSString *> *settingsTitles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        settingsTitles = [NSSet setWithArray:@[
            @"General", @"Appearance", @"Apple Accounts", @"Intelligence",
            @"Behaviors", @"Navigation", @"Notifications", @"Editing",
            @"Shortcuts", @"Source Control", @"Components", @"Locations",
            @"通用", @"外观", @"Apple 账户", @"智能", @"行为", @"导航",
            @"通知", @"编辑", @"快捷键", @"源代码管理", @"组件", @"位置",
        ]];
    });
    if ([settingsTitles containsObject:window.title ?: @""]) return YES;
    return NO;
}

static void XZHTranslateVisibleInterface(void) {
    // IDEKit is loaded lazily. Install exact dictionary-backed getter hooks as
    // soon as its model classes appear, then keep retrying harmlessly.
    XZHInstallLoadedPrivateModelHooks();
    NSInteger menuChanges = XZHTranslateMenu(NSApp.mainMenu);
    if (menuChanges > 0 && XZHRuntimeMarkerPath) {
        [@"ok\n" writeToFile:XZHRuntimeMarkerPath atomically:YES
                     encoding:NSUTF8StringEncoding error:nil];
    }
    for (NSWindow *window in NSApp.windows) {
        XZHTranslateView(window.contentView, XZHAllowsSelectableStaticLabels(window));
    }
}

static void XZHScheduleVisibleInterfaceTranslation(void) {
    if (XZHProbeMode || XZHVisibleScanScheduled) return;
    XZHVisibleScanScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        XZHVisibleScanScheduled = NO;
        XZHTranslateVisibleInterface();
    });
}

static void XZHInstallHooks(void) {
    if (XZHDidInstallHooks) return;
    XZHDidInstallHooks = YES;
    XZHSwizzle([NSBundle class], @selector(localizedStringForKey:value:table:), @selector(xzh_localizedStringForKey:value:table:));
    XZHSwizzle([NSMenu class], @selector(setTitle:), @selector(xzh_setTitle:));
    XZHSwizzle([NSMenuItem class], @selector(setTitle:), @selector(xzh_setTitle:));
    XZHSwizzle([NSMenuItem class], @selector(setAttributedTitle:), @selector(xzh_setAttributedTitle:));
    XZHSwizzle([NSButton class], @selector(setTitle:), @selector(xzh_setTitle:));
    XZHSwizzle([NSButton class], @selector(setAttributedTitle:), @selector(xzh_setAttributedTitle:));
    XZHSwizzle([NSTabViewItem class], @selector(setLabel:), @selector(xzh_setLabel:));
    XZHSwizzle([NSSegmentedControl class], @selector(setLabel:forSegment:), @selector(xzh_setLabel:forSegment:));
    XZHSwizzle([NSTableColumn class], @selector(setTitle:), @selector(xzh_setTitle:));
    XZHSwizzle([NSTextField class], @selector(setStringValue:), @selector(xzh_setStringValue:));
    XZHSwizzle([NSTextField class], @selector(setAttributedStringValue:), @selector(xzh_setAttributedStringValue:));
    XZHSwizzle([NSTextField class], @selector(setPlaceholderString:), @selector(xzh_setPlaceholderString:));
    XZHSwizzle([NSTextField class], @selector(setPlaceholderAttributedString:), @selector(xzh_setPlaceholderAttributedString:));
    XZHSwizzle([NSView class], @selector(addSubview:), @selector(xzh_addSubview:));
}

@interface NSBundle (XcodeZH)
- (NSString *)xzh_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName;
@end

@interface NSView (XcodeZH)
- (void)xzh_addSubview:(NSView *)view;
@end
@implementation NSView (XcodeZH)
- (void)xzh_addSubview:(NSView *)view {
    [self xzh_addSubview:view];
    XZHScheduleVisibleInterfaceTranslation();
}
@end
@implementation NSBundle (XcodeZH)
- (NSString *)xzh_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    NSString *result = [self xzh_localizedStringForKey:key value:value table:tableName];
    XZHLogBundleLookup(self, key, tableName, result);
    return XZHTranslate(result, @"bundle");
}
@end

@interface NSMenu (XcodeZH)
- (void)xzh_setTitle:(NSString *)title;
@end
@implementation NSMenu (XcodeZH)
- (void)xzh_setTitle:(NSString *)title { [self xzh_setTitle:XZHTranslate(title, @"menu-container-set")]; }
@end

@interface NSMenuItem (XcodeZH)
- (void)xzh_setTitle:(NSString *)title;
- (void)xzh_setAttributedTitle:(NSAttributedString *)title;
@end
@implementation NSMenuItem (XcodeZH)
- (void)xzh_setTitle:(NSString *)title { [self xzh_setTitle:XZHTranslateMenuText(title, @"menu")]; }
- (void)xzh_setAttributedTitle:(NSAttributedString *)title {
    if (!title) { [self xzh_setAttributedTitle:title]; return; }
    NSString *translated = XZHTranslateMenuText(title.string, @"menu-attributed");
    if ([translated isEqualToString:title.string]) {
        [self xzh_setAttributedTitle:title];
        return;
    }
    NSMutableAttributedString *output = [title mutableCopy];
    [output replaceCharactersInRange:NSMakeRange(0, output.length) withString:translated];
    [self xzh_setAttributedTitle:output];
}
@end

@interface NSButton (XcodeZH)
- (void)xzh_setTitle:(NSString *)title;
- (void)xzh_setAttributedTitle:(NSAttributedString *)title;
@end
@implementation NSButton (XcodeZH)
- (void)xzh_setTitle:(NSString *)title { [self xzh_setTitle:XZHTranslate(title, @"button")]; }
- (void)xzh_setAttributedTitle:(NSAttributedString *)title {
    [self xzh_setAttributedTitle:XZHTranslateAttributed(title, @"button-attributed")];
}
@end

@interface NSTabViewItem (XcodeZH)
- (void)xzh_setLabel:(NSString *)label;
@end
@implementation NSTabViewItem (XcodeZH)
- (void)xzh_setLabel:(NSString *)label { [self xzh_setLabel:XZHTranslate(label, @"tab")]; }
@end

@interface NSSegmentedControl (XcodeZH)
- (void)xzh_setLabel:(NSString *)label forSegment:(NSInteger)segment;
@end
@implementation NSSegmentedControl (XcodeZH)
- (void)xzh_setLabel:(NSString *)label forSegment:(NSInteger)segment {
    [self xzh_setLabel:XZHTranslate(label, @"segment") forSegment:segment];
}
@end

@interface NSTableColumn (XcodeZH)
- (void)xzh_setTitle:(NSString *)title;
@end
@implementation NSTableColumn (XcodeZH)
- (void)xzh_setTitle:(NSString *)title {
    [self xzh_setTitle:XZHTranslate(title, @"table-column")];
}
@end

@interface NSTextField (XcodeZH)
- (void)xzh_setStringValue:(NSString *)value;
- (void)xzh_setAttributedStringValue:(NSAttributedString *)value;
- (void)xzh_setPlaceholderString:(NSString *)value;
- (void)xzh_setPlaceholderAttributedString:(NSAttributedString *)value;
@end
@implementation NSTextField (XcodeZH)
- (void)xzh_setStringValue:(NSString *)value {
    NSString *output = value;
    BOOL allowSelectable = XZHAllowsSelectableStaticLabels(self.window);
    if ([self isEditable]) {
        output = XZHTranslateBuildSettingField(self, value, @"build-setting");
    } else if (![self isSelectable] || allowSelectable) {
        output = XZHTranslate(value, @"label");
    }
    [self xzh_setStringValue:output];
}
- (void)xzh_setAttributedStringValue:(NSAttributedString *)value {
    NSAttributedString *output = value;
    BOOL allowSelectable = XZHAllowsSelectableStaticLabels(self.window);
    if (![self isEditable] && (![self isSelectable] || allowSelectable)) {
        output = XZHTranslateAttributed(value, @"label-attributed");
    }
    [self xzh_setAttributedStringValue:output];
}
- (void)xzh_setPlaceholderString:(NSString *)value {
    [self xzh_setPlaceholderString:XZHTranslate(value, @"placeholder")];
}
- (void)xzh_setPlaceholderAttributedString:(NSAttributedString *)value {
    [self xzh_setPlaceholderAttributedString:
        XZHTranslateAttributed(value, @"placeholder-attributed")];
}
@end

static NSDictionary *XZHLoadCatalog(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [root isKindOfClass:[NSDictionary class]] ? root : nil;
}

__attribute__((constructor)) static void XZHInitialize(void) {
    NSDictionary *environment = [[NSProcessInfo processInfo] environment];
    // DYLD variables must not leak into Xcode's arm64e helper processes. Some of
    // those helpers launch before the UI is ready and will abort if they inherit
    // an arm64-only injected library.
    unsetenv("DYLD_INSERT_LIBRARIES");
    unsetenv("DYLD_PRINT_LIBRARIES");
    NSString *loadMarker = environment[@"XCODEZH_LOAD_MARKER"];
    if (loadMarker) {
        [@"loaded\n" writeToFile:loadMarker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    XZHProbeMode = [environment[@"XCODEZH_PROBE"] boolValue];
    XZHHitsPath = environment[@"XCODEZH_HITS_LOG"];
    XZHUnmatchedPath = environment[@"XCODEZH_UNMATCHED_LOG"];
    XZHBundleLookupPath = environment[@"XCODEZH_BUNDLE_LOOKUP_LOG"];
    XZHRuntimeMarkerPath = environment[@"XCODEZH_PROBE_MARKER"];
    NSString *settingsRange = environment[@"XCODEZH_SETTINGS_PLAIN_LABEL_RANGE"];
    NSMutableSet<NSString *> *scopedImages = [NSMutableSet set];
    for (NSString *path in [environment[@"XCODEZH_SCOPED_TEXT_IMAGES"]
             componentsSeparatedByString:@"\n"]) {
        if (path.length > 0) {
            [scopedImages addObject:[path stringByResolvingSymlinksInPath]];
        }
    }
    XZHScopedTextImages = [scopedImages copy];
    XZHSettingsPanelImage = [environment[@"XCODEZH_SETTINGS_PANEL_IMAGE"]
        stringByResolvingSymlinksInPath];
    unsigned long long settingsStart = 0, settingsEnd = 0;
    if (sscanf(settingsRange.UTF8String ?: "", "%llx-%llx",
               &settingsStart, &settingsEnd) == 2 && settingsStart < settingsEnd) {
        XZHSettingsPlainLabelStart = (uintptr_t)settingsStart;
        XZHSettingsPlainLabelEnd = (uintptr_t)settingsEnd;
    }
    XZHHits = [NSMutableSet set];
    XZHUnmatched = [NSMutableSet set];
    XZHBundleLookups = [NSMutableSet set];
    if (XZHProbeMode) {
        XZHTranslations = @{
            @"Help": @"帮助（探针）",
            @"XcodeZH SwiftUI Probe": @"XcodeZH SwiftUI 探针",
            @"XcodeZH Scoped Text Probe": @"XcodeZH 作用域文本探针",
            @"General": @"通用",
        };
        XZHScopedTextKeys = [NSSet setWithObject:@"XcodeZH Scoped Text Probe"];
    } else {
        NSDictionary *catalog = XZHLoadCatalog(environment[@"XCODEZH_TRANSLATIONS"]);
        XZHTranslations = [catalog[@"translations"] isKindOfClass:[NSDictionary class]]
            ? catalog[@"translations"] : nil;
        NSArray *scopedKeys = [catalog[@"scopedTextKeys"] isKindOfClass:[NSArray class]]
            ? catalog[@"scopedTextKeys"] : @[];
        XZHScopedTextKeys = [NSSet setWithArray:scopedKeys];
        NSArray *substringKeys = [catalog[@"scopedAttributedSubstringKeys"]
            isKindOfClass:[NSArray class]] ? catalog[@"scopedAttributedSubstringKeys"] : @[];
        XZHScopedAttributedSubstringKeys = [NSSet setWithArray:substringKeys];
    }
    if (!XZHTranslations) return;
    XZHTranslatedValues = [NSSet setWithArray:XZHTranslations.allValues];

    XZHInstallHooks();
    if (XZHProbeMode) {
        // Keep the probe synchronous. Xcode 27 can spend over a minute loading
        // plug-ins before servicing the main dispatch queue.
        NSMenuItem *probe = [[NSMenuItem alloc] initWithTitle:@"Help" action:nil keyEquivalent:@""];
        probe.title = @"Help"; // initWithTitle: may bypass the setTitle: setter.
        BOOL passed = [[probe title] isEqualToString:@"帮助（探针）"];
        NSString *marker = environment[@"XCODEZH_PROBE_MARKER"];
        if (passed && marker) [@"ok\n" writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return;
    }

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:NSApplicationDidFinishLaunchingNotification
                       object:nil queue:[NSOperationQueue mainQueue]
                   usingBlock:^(__unused NSNotification *note) {
        XZHTranslateVisibleInterface();
        // SwiftUI and reusable AppKit cells are rebuilt when tabs and settings
        // panes switch. Re-scan non-editable UI controls so translations remain
        // stable while source editors, consoles and editable project text stay
        // outside the writable surface.
        [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES
                                           block:^(__unused NSTimer *timer) {
            XZHTranslateVisibleInterface();
        }];
        XZHScheduleVisibleInterfaceTranslation();
    }];
    [center addObserverForName:NSWindowDidBecomeKeyNotification
                       object:nil queue:[NSOperationQueue mainQueue]
                   usingBlock:^(__unused NSNotification *note) {
        XZHScheduleVisibleInterfaceTranslation();
    }];
    [center addObserverForName:NSWindowDidUpdateNotification
                       object:nil queue:[NSOperationQueue mainQueue]
                   usingBlock:^(__unused NSNotification *note) {
        XZHScheduleVisibleInterfaceTranslation();
    }];
}
