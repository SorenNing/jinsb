// BaimoZip.h - minimal ZIP reader/writer for IPA handling (store + deflate).
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface BaimoZip : NSObject
// Extract zip at src into directory dst (created). Returns NO + error on failure.
+ (BOOL)extractZipAtPath:(NSString *)src toDirectory:(NSString *)dst error:(NSError **)error;
// Zip directory contents (recursively, paths relative to dir) into dst zip file.
+ (BOOL)zipDirectory:(NSString *)dir toPath:(NSString *)dst error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
