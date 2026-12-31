// From Encore-Lite/tweak/patcher/main.mm. See Tools/sync_standalone.py.

static bool isRootHides(NSString *rel) {
    static NSSet *const names = [NSSet setWithObjects:@".jbroot", @".original", @".tweaked", @".prelib", @".rebuild", nil];
    return [names containsObject:rel.lastPathComponent];
}
static NSArray<NSString *> *filesBelow(NSString *root) {
    NSMutableArray *out = [NSMutableArray array];
    NSDirectoryEnumerator *e = [NSFileManager.defaultManager enumeratorAtPath:root];
    for (NSString *rel in e) if ([rel isEqual:@"Watch"] || [rel isEqual:@"WatchKitSupport2"] || isRootHides(rel)) [e skipDescendants];
    else if ([e.fileAttributes.fileType isEqual:NSFileTypeRegular]) [out addObject:rel];
    return [out sortedArrayUsingSelector:@selector(compare:)];
}
static NSDictionary *infoOf(NSString *bundle) {
    return [NSDictionary dictionaryWithContentsOfFile:[bundle stringByAppendingPathComponent:@"Info.plist"]];
}
static NSString *text(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }

static NSArray<NSString *> *widgetExtensions(NSString *app) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *rel in filesBelow(app)) {
        NSString *folder = rel.stringByDeletingLastPathComponent;
        if (![rel.lastPathComponent isEqual:@"Info.plist"] || ![folder.pathExtension isEqual:@"appex"]) continue;
        id extension = infoOf([app stringByAppendingPathComponent:folder])[@"NSExtension"];
        if ([extension isKindOfClass:NSDictionary.class] && [text(extension[@"NSExtensionPointIdentifier"]) isEqual:@"com.apple.widgetkit-extension"])
            [out addObject:[folder stringByAppendingString:@"/"]];
    }
    return out;
}

static void lowerMinimum(NSString *bundle, NSString *system) {
    NSString *path = [bundle stringByAppendingPathComponent:@"Info.plist"]; NSPropertyListFormat format = NSPropertyListBinaryFormat_v1_0;
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSMutableDictionary *info = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainers format:&format error:nil] : nil;
    if (![info isKindOfClass:NSDictionary.class]) fail(@"cannot read %@", path);
    if (ELVersionNumber(text(info[@"MinimumOSVersion"])) > ELVersionNumber(system)) {
        if (!info[@"EncoreMinimumOSVersion"]) info[@"EncoreMinimumOSVersion"] = info[@"MinimumOSVersion"];
        info[@"MinimumOSVersion"] = system;
    }
    [info removeObjectForKey:@"UISupportedDevices"];            // the App Store names the one model it was made for
    data = [NSPropertyListSerialization dataWithPropertyList:info format:format options:0 error:nil];
    if (!data) fail(@"cannot write %@", path);
    writeFile(path, data.bytes, data.length, nullptr); chmod(path.fileSystemRepresentation, 0644);
}
static NSArray<NSString *> *extensionsOf(NSString *app) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *folder in @[@"PlugIns", @"Extensions"])
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[app stringByAppendingPathComponent:folder] error:nil])
            if ([name.pathExtension isEqual:@"appex"]) [out addObject:[folder stringByAppendingPathComponent:name]];
    return out;
}
