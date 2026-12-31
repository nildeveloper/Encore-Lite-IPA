#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// File processing only. No installation, execution or signing of the selected app.
@interface ELBridge : NSObject
+ (NSDictionary<NSString *, id> *)inspectDevice NS_SWIFT_NAME(inspectDevice());
+ (BOOL)isRootHideMetadata:(NSString *)name NS_SWIFT_NAME(isRootHideMetadata(_:));
+ (NSDictionary<NSString *, id> *)prepareBundles:(NSString *)app version:(uint32_t)version
    NS_SWIFT_NAME(prepareBundles(_:version:));
+ (uint32_t)versionNumber:(NSString *)version NS_SWIFT_NAME(versionNumber(_:));
+ (nullable NSString *)componentKey:(uint32_t)version NS_SWIFT_NAME(componentKey(_:));
+ (NSDictionary<NSString *, id> *)processApp:(NSString *)app
                                 executable:(NSString *)executable
                                     assets:(NSString *)assets
                                    version:(uint32_t)version
                                     output:(NSString *)output
                                   progress:(void (^)(NSString *, double))progress
    NS_SWIFT_NAME(process(_:executable:assets:version:output:progress:));
@end

NS_ASSUME_NONNULL_END
