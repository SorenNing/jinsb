// BaimoZip.m - minimal ZIP reader/writer (store + raw deflate via libcompression).
#import "BaimoZip.h"
#import <compression.h>
#include <string.h>

static uint32_t rd32(const uint8_t *p) { return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint16_t rd16(const uint8_t *p) { return p[0] | (p[1] << 8); }
static void wr32(uint8_t *p, uint32_t v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }
static void wr16(uint8_t *p, uint16_t v) { p[0] = v; p[1] = v >> 8; }

static uint32_t crc32_of(const uint8_t *buf, size_t len) {
    static uint32_t table[256]; static dispatch_once_t once;
    dispatch_once(&once, ^{ for (uint32_t i = 0; i < 256; i++) { uint32_t c = i; for (int k = 0; k < 8; k++) c = (c & 1) ? 0xEDB88320 ^ (c >> 1) : c >> 1; table[i] = c; } });
    uint32_t c = 0xFFFFFFFF;
    for (size_t i = 0; i < len; i++) c = table[(c ^ buf[i]) & 0xFF] ^ (c >> 8);
    return c ^ 0xFFFFFFFF;
}

static NSError *bmErr(NSString *msg) { return [NSError errorWithDomain:@"BaimoZip" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; }

@implementation BaimoZip

+ (BOOL)extractZipAtPath:(NSString *)src toDirectory:(NSString *)dst error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:src];
    if (!data) { if (error) *error = bmErr(@"读不到 IPA 文件"); return NO; }
    const uint8_t *b = data.bytes; size_t n = data.length;
    // find End Of Central Directory
    size_t eocd = SIZE_MAX;
    for (size_t i = n > 22 ? n - 22 : 0;; i--) {
        if (rd32(b + i) == 0x06054b50) { eocd = i; break; }
        if (i == 0) break;
    }
    if (eocd == SIZE_MAX) { if (error) *error = bmErr(@"不是有效的 IPA/ZIP 文件"); return NO; }
    uint32_t count = rd16(b + eocd + 10);
    size_t cd = rd32(b + eocd + 16);
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
    for (uint32_t i = 0; i < count; i++) {
        if (cd + 46 > n || rd32(b + cd) != 0x02014b50) break;
        uint16_t method = rd16(b + cd + 10);
        uint32_t csize = rd32(b + cd + 20), usize = rd32(b + cd + 24);
        uint16_t nlen = rd16(b + cd + 28), elen = rd16(b + cd + 30), clen = rd16(b + cd + 32);
        uint32_t lho = rd32(b + cd + 42);
        NSString *name = [[NSString alloc] initWithBytes:b + cd + 46 length:nlen encoding:NSUTF8StringEncoding];
        cd += 46 + nlen + elen + clen;
        if (!name.length || [name containsString:@".."]) continue;
        NSString *out = [dst stringByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) { [fm createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil]; continue; }
        if (lho + 30 > n || rd32(b + lho) != 0x04034b50) continue;
        size_t dataOff = lho + 30 + rd16(b + lho + 26) + rd16(b + lho + 28);
        if (dataOff + csize > n) continue;
        NSData *raw = nil;
        if (method == 0) {
            raw = [NSData dataWithBytes:b + dataOff length:csize];
        } else if (method == 8) {
            NSMutableData *buf = [NSMutableData dataWithLength:usize];
            size_t got = compression_decode_buffer(buf.mutableBytes, usize, b + dataOff, csize, NULL, COMPRESSION_ZLIB);
            if (got != usize) { if (error) *error = bmErr([NSString stringWithFormat:@"解压失败：%@", name]); return NO; }
            raw = buf;
        } else { if (error) *error = bmErr(@"IPA 里有不支持的压缩方式"); return NO; }
        [fm createDirectoryAtPath:out.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        // preserve executable bit for files that look like binaries is handled by caller chmod on Payload
        if (![raw writeToFile:out atomically:NO]) { if (error) *error = bmErr([NSString stringWithFormat:@"写文件失败：%@", name]); return NO; }
    }
    return YES;
}

+ (BOOL)zipDirectory:(NSString *)dir toPath:(NSString *)dst error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableData *out = [NSMutableData data];
    NSMutableArray *central = [NSMutableArray array];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:dir];
    for (NSString *rel in en) {
        NSString *full = [dir stringByAppendingPathComponent:rel];
        BOOL isDir = NO; [fm fileExistsAtPath:full isDirectory:&isDir];
        if (isDir) continue;
        NSData *raw = [NSData dataWithContentsOfFile:full];
        if (!raw) continue;
        // deflate (raw) if it shrinks, else store
        NSMutableData *comp = [NSMutableData dataWithLength:raw.length + 1024];
        size_t clen = raw.length ? compression_encode_buffer(comp.mutableBytes, comp.length, raw.bytes, raw.length, NULL, COMPRESSION_ZLIB) : 0;
        BOOL deflated = clen > 0 && clen < raw.length;
        NSData *payload = deflated ? [comp subdataWithRange:NSMakeRange(0, clen)] : raw;
        uint32_t crc = crc32_of(raw.bytes, raw.length);
        NSData *nameData = [rel dataUsingEncoding:NSUTF8StringEncoding];
        uint32_t offset = (uint32_t)out.length;
        uint8_t lh[30] = {0};
        wr32(lh, 0x04034b50); wr16(lh + 4, 20); wr16(lh + 6, 0x0800);
        wr16(lh + 8, deflated ? 8 : 0);
        wr32(lh + 14, crc); wr32(lh + 18, (uint32_t)payload.length); wr32(lh + 22, (uint32_t)raw.length);
        wr16(lh + 26, (uint16_t)nameData.length);
        [out appendBytes:lh length:30]; [out appendData:nameData]; [out appendData:payload];
        NSMutableData *ch = [NSMutableData dataWithLength:46];
        uint8_t *c = ch.mutableBytes;
        wr32(c, 0x02014b50); wr16(c + 4, 20); wr16(c + 6, 20); wr16(c + 8, 0x0800);
        wr16(c + 10, deflated ? 8 : 0);
        wr32(c + 16, crc); wr32(c + 20, (uint32_t)payload.length); wr32(c + 24, (uint32_t)raw.length);
        wr16(c + 28, (uint16_t)nameData.length);
        // external attrs: regular file 0755 in high 16 bits so executables stay executable
        wr32(c + 38, (uint32_t)(0100755 << 16));
        wr32(c + 42, offset);
        [ch appendData:nameData];
        [central addObject:ch];
    }
    uint32_t cdOff = (uint32_t)out.length;
    for (NSData *ch in central) [out appendData:ch];
    uint8_t eo[22] = {0};
    wr32(eo, 0x06054b50);
    wr16(eo + 8, (uint16_t)central.count); wr16(eo + 10, (uint16_t)central.count);
    wr32(eo + 12, (uint32_t)out.length - cdOff); wr32(eo + 16, cdOff);
    [out appendBytes:eo length:22];
    if (![out writeToFile:dst atomically:YES]) { if (error) *error = bmErr(@"打包 IPA 失败"); return NO; }
    return YES;
}
@end
