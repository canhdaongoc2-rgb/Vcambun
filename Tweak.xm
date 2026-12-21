#include <substrate.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>

@interface VCamCore : NSObject
+ (instancetype)shared;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) NSInteger sourceType;
@property (nonatomic, assign) BOOL sharpen;
@property (nonatomic, assign) CGFloat sharpenAmount;
@property (nonatomic, assign) BOOL mirror;
@property (nonatomic, assign) CGFloat brightness;
@property (nonatomic, assign) CGFloat saturation;
@property (nonatomic, assign) BOOL watermark;
@property (nonatomic, copy)   NSString *watermarkText;
- (void)reload;
@end

@implementation VCamCore {
    NSTimeInterval _lastLoad;
}
+ (instancetype)shared {
    static VCamCore *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [VCamCore new]; [s reload]; });
    return s;
}
- (void)reload {
    CFStringRef app = CFSTR("com.you.vcam");
    #define GETBOOL(k, d) ({ id v = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR(k), app); v ? [v boolValue] : d; })
    #define GETNUM(k, d)  ({ id v = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR(k), app); v ? [v doubleValue] : d; })
    #define GETSTR(k, d)  ({ id v = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR(k), app); [v isKindOfClass:[NSString class]] ? v : d; })
    self.enabled       = GETBOOL("enabled", YES);
    self.sourceType    = (NSInteger)GETNUM("sourceType", 0);
    self.sharpen       = GETBOOL("sharpen", YES);
    self.sharpenAmount = GETNUM("sharpenAmount", 0.6);
    self.mirror        = GETBOOL("mirror", NO);
    self.brightness    = GETNUM("brightness", 0.0);
    self.saturation    = GETNUM("saturation", 1.0);
    self.watermark     = GETBOOL("watermark", NO);
    self.watermarkText = GETSTR("watermarkText", @"");
    _lastLoad = [NSDate date].timeIntervalSince1970;
}
- (void)lazyReload {
    if ([NSDate date].timeIntervalSince1970 - _lastLoad > 2.0) [self reload];
}
@end

@interface VCamFilter : NSObject
+ (instancetype)shared;
- (CMSampleBufferRef)replaceSampleBuffer:(CMSampleBufferRef)original;
- (void)invalidateCache;
@end

@implementation VCamFilter {
    CIContext *_ciCtx;
    UIImage *_imgCache;
    NSDate *_imgDate;
    NSString *_imgPath;
    AVAssetReader *_reader;
    AVAssetReaderTrackOutput *_trackOut;
    NSDate *_videoDate;
    NSString *_videoPath;
}
+ (instancetype)shared {
    static VCamFilter *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [VCamFilter new]; });
    return s;
}
- (instancetype)init {
    if (self = [super init]) _ciCtx = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @NO}];
    return self;
}
- (NSString *)mediaDir  { return @"/var/mobile/Media/VCam"; }
- (NSString *)imagePath { return [[self mediaDir] stringByAppendingPathComponent:@"image.jpg"]; }
- (NSString *)videoPath { return [[self mediaDir] stringByAppendingPathComponent:@"video.mp4"]; }

- (UIImage *)currentImage {
    NSString *p = [self imagePath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:p]) return nil;
    NSDate *m = [fm attributesOfItemAtPath:p error:nil][NSFileModificationDate];
    if (_imgCache && _imgDate == m && [_imgPath isEqualToString:p]) return _imgCache;
    _imgCache = [UIImage imageWithContentsOfFile:p];
    _imgDate = m; _imgPath = p;
    return _imgCache;
}

- (void)ensureReader {
    NSString *p = [self videoPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:p]) { _reader = nil; _trackOut = nil; _videoPath = nil; return; }
    NSDate *m = [fm attributesOfItemAtPath:p error:nil][NSFileModificationDate];
    if (_reader && _videoDate == m && [_videoPath isEqualToString:p]) return;
    _videoDate = m; _videoPath = p;
    AVAsset *asset = [AVAsset assetWithURL:[NSURL fileURLWithPath:p]];
    AVAssetTrack *track = asset.tracks.firstObject;
    if (!track) { _reader = nil; _trackOut = nil; return; }
    NSError *err = nil;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:&err];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }];
    o.alwaysCopiesSampleData = NO;
    [r addOutput:o];
    [r startReading];
    _reader = r; _trackOut = o;
}

- (UIImage *)nextVideoFrame {
    [self ensureReader];
    if (!_reader || !_trackOut) return nil;
    CMSampleBufferRef sb = [_trackOut copyNextSampleBuffer];
    if (!sb) {
        [_reader cancelReading]; _reader = nil; _trackOut = nil;
        [self ensureReader];
        sb = [_trackOut copyNextSampleBuffer];
        if (!sb) return nil;
    }
    CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(sb);
    UIImage *img = nil;
    if (pb) {
        CIImage *ci = [CIImage imageWithCVPixelBuffer:pb];
        CGImageRef cg = [_ciCtx createCGImage:ci fromRect:ci.extent];
        if (cg) { img = [UIImage imageWithCGImage:cg]; CGImageRelease(cg); }
    }
    CFRelease(sb);
    return img;
}

- (UIImage *)applyFilters:(UIImage *)image {
    VCamCore *c = [VCamCore shared];
    CIImage *ci = [CIImage imageWithCGImage:image.CGImage];
    if (c.brightness != 0.0 || c.saturation != 1.0) {
        CIFilter *cc = [CIFilter filterWithName:@"CIColorControls"];
        [cc setValue:ci forKey:kCIInputImageKey];
        [cc setValue:@(c.brightness) forKey:kCIInputBrightnessKey];
        [cc setValue:@(c.saturation) forKey:kCIInputSaturationKey];
        if (cc.outputImage) ci = cc.outputImage;
    }
    if (c.sharpen && c.sharpenAmount > 0) {
        CIFilter *sh = [CIFilter filterWithName:@"CISharpenLuminance"];
        [sh setValue:ci forKey:kCIInputImageKey];
        [sh setValue:@(c.sharpenAmount) forKey:kCIInputSharpnessKey];
        if (sh.outputImage) ci = sh.outputImage;
    }
    CGImageRef cg = [_ciCtx createCGImage:ci fromRect:ci.extent];
    UIImage *out = cg ? [UIImage imageWithCGImage:cg] : image;
    if (cg) CGImageRelease(cg);
    return out;
}

- (CVPixelBufferRef)makePixelBufferFromImage:(UIImage *)image width:(size_t)w height:(size_t)h {
    CVPixelBufferRef pb = NULL;
    NSDictionary *attrs = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
    if (CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &pb) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(pb, 0);
    void *base = CVPixelBufferGetBaseAddress(pb);
    size_t bpr = CVPixelBufferGetBytesPerRow(pb);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(base, w, h, 8, bpr, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) { CVPixelBufferUnlockBaseAddress(pb, 0); CVPixelBufferRelease(pb); return NULL; }
    VCamCore *c = [VCamCore shared];
    UIImage *proc = [self applyFilters:image];
    CGContextSaveGState(ctx);
    if (c.mirror) { CGContextTranslateCTM(ctx, w, 0); CGContextScaleCTM(ctx, -1, 1); }
    CGSize is = proc.size;
    CGFloat s = MAX(w / is.width, h / is.height);
    CGFloat dw = is.width * s, dh = is.height * s;
    CGContextDrawImage(ctx, CGRectMake((w - dw) / 2.0, (h - dh) / 2.0, dw, dh), proc.CGImage);
    CGContextRestoreGState(ctx);
    if (c.watermark && c.watermarkText.length) {
        UIGraphicsPushContext(ctx);
        NSDictionary *attr = @{ NSFontAttributeName: [UIFont boldSystemFontOfSize:MAX(14, h / 40.0)],
                                NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.85] };
        CGSize ts = [c.watermarkText sizeWithAttributes:attr];
        [c.watermarkText drawAtPoint:CGPointMake(w - ts.width - 12, h - ts.height - 12) withAttributes:attr];
        UIGraphicsPopContext();
    }
    CGContextRelease(ctx);
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

- (CMSampleBufferRef)replaceSampleBuffer:(CMSampleBufferRef)original {
    VCamCore *c = [VCamCore shared];
    UIImage *img = (c.sourceType == 0) ? [self currentImage] : [self nextVideoFrame];
    if (!img) return NULL;
    CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(original);
    CMVideoDimensions dims = CMVideoFormatDescriptionGetDimensions(fmt);
    size_t w = dims.width, h = dims.height;
    if (w == 0 || h == 0) return NULL;
    CVPixelBufferRef pb = [self makePixelBufferFromImage:img width:w height:h];
    if (!pb) return NULL;
    CMSampleTimingInfo timing;
    CMSampleBufferGetSampleTimingInfo(original, 0, &timing);
    CMVideoFormatDescriptionRef newFmt = NULL;
    CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault, pb, &newFmt);
    CMSampleBufferRef out = NULL;
    CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault, pb, newFmt, &timing, &out);
    CVPixelBufferRelease(pb);
    if (newFmt) CFRelease(newFmt);
    return out;
}
@end

@interface VCamDelegateProxy : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
- (instancetype)initWithDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate;
@end

@implementation VCamDelegateProxy {
    __weak id<AVCaptureVideoDataOutputSampleBufferDelegate> _delegate;
}
- (instancetype)initWithDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate {
    if (self = [super init]) _delegate = delegate;
    return self;
}
- (BOOL)respondsToSelector:(SEL)aSelector {
    if ([super respondsToSelector:aSelector]) return YES;
    return [_delegate respondsToSelector:aSelector];
}
- (void)forwardInvocation:(NSInvocation *)inv {
    if ([_delegate respondsToSelector:inv.selector]) [inv invokeWithTarget:_delegate];
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection {
    [[VCamCore shared] lazyReload];
    if (![VCamCore shared].enabled) {
        [_delegate captureOutput:output didOutputSampleBuffer:sampleBuffer fromConnection:connection];
        return;
    }
    CMSampleBufferRef replaced = [[VCamFilter shared] replaceSampleBuffer:sampleBuffer];
    CMSampleBufferRef passed = replaced ?: sampleBuffer;
    if ([_delegate respondsToSelector:@selector(captureOutput:didOutputSampleBuffer:fromConnection:)]) {
        [_delegate captureOutput:output didOutputSampleBuffer:passed fromConnection:connection];
    }
    if (replaced && replaced != sampleBuffer) CFRelease(replaced);
}
- (void)captureOutput:(AVCaptureOutput *)output didDropSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection {
    if ([_delegate respondsToSelector:@selector(captureOutput:didDropSampleBuffer:fromConnection:)]) {
        [_delegate captureOutput:output didDropSampleBuffer:sampleBuffer fromConnection:connection];
    }
}
@end

%hook AVCaptureVideoDataOutput
- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate queue:(dispatch_queue_t)queue {
    if (delegate && [delegate conformsToProtocol:@protocol(AVCaptureVideoDataOutputSampleBufferDelegate)]) {
        VCamDelegateProxy *proxy = [[VCamDelegateProxy alloc] initWithDelegate:delegate];
        %orig(proxy, queue);
    } else {
        %orig(delegate, queue);
    }
}
%end

%ctor {
    [[VCamCore shared] reload];
}
