//
//  POPPath.h
//  PullOver X
//
//  jinsb port: there is no preference bundle on a stock device, so paths into it
//  resolve to nil and callers fall back to their built-in defaults (e.g.
//  POLocalization returns the unlocalized key). The upstream rootless/roothide
//  headers do not exist in the iPhoneOS SDK used by tools/add_tweak.sh.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NS_INLINE NSString * _Nullable POPPath(NSString *path) {
    (void)path;
    return nil;
}

NS_ASSUME_NONNULL_END
