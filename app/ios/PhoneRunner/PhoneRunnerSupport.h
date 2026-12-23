#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface PhoneRunnerSupport : NSObject
+ (NSArray<NSString *> *)activeBundleIDs;
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)installedApps;
+ (BOOL)touchAt:(CGPoint)point seconds:(NSTimeInterval)seconds;
+ (BOOL)dragFrom:(CGPoint)start to:(CGPoint)end seconds:(NSTimeInterval)seconds;
@end

NS_ASSUME_NONNULL_END
