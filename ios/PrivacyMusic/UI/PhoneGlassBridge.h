#import <UIKit/UIKit.h>

/// The build runner uses an older SDK. Only the public UIKit factory is looked up at runtime.
@protocol PMGlassFactory <NSObject>
+ (UIVisualEffect * _Nullable)effectWithStyle:(NSInteger)style;
@end

static inline UIVisualEffect * _Nullable PMRegularGlass(void) {
    Class<PMGlassFactory> factory = NSClassFromString(@"UIGlassEffect");
    if (![(id)factory respondsToSelector:@selector(effectWithStyle:)]) return nil;
    UIVisualEffect *glass = [factory effectWithStyle:0];
    if ([glass respondsToSelector:NSSelectorFromString(@"setInteractive:")]) {
        [glass setValue:@YES forKey:@"interactive"];
    }
    return glass;
}
