// SPDX-License-Identifier: GPL-2.0-only
// See Ps2Bridge.h. Everything Play!-specific stays in this file and in ios/ps2/core.

#import "Ps2Bridge.h"

#import <QuartzCore/QuartzCore.h>

#include "ps2_jit_allocator.h"
#include "ps2_session.h"
#include "ui_ios/GSH_OpenGLiOS.h"
#if defined(HAS_GSH_VULKAN)
#include "ui_ios/GSH_VulkaniOS.h"
#endif
#include "sound/SH_OpenAL/SH_OpenAL.h"

#pragma mark - Render views

@interface Ps2GLRenderView : Ps2RenderView
@end

@interface Ps2MetalRenderView : Ps2RenderView
@end

@implementation Ps2RenderView

+ (Ps2RenderView*)viewWithRenderer:(Ps2Renderer)renderer
{
#if defined(HAS_GSH_VULKAN)
    if(renderer == Ps2RendererVulkan)
    {
        return [[Ps2MetalRenderView alloc] initWithFrame:CGRectZero];
    }
#endif
    return [[Ps2GLRenderView alloc] initWithFrame:CGRectZero];
}

- (Ps2Renderer)renderer
{
    return Ps2RendererOpenGL;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if(self)
    {
        // Full pixel resolution, as Play!'s own RenderView does.
        self.contentScaleFactor = UIScreen.mainScreen.scale;
        self.layer.opaque = YES;
        self.backgroundColor = UIColor.blackColor;
    }
    return self;
}

@end

@implementation Ps2GLRenderView

+ (Class)layerClass
{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [CAEAGLLayer class];
#pragma clang diagnostic pop
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if(self)
    {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CAEAGLLayer* layer = (CAEAGLLayer*)self.layer;
        layer.drawableProperties = @{
            kEAGLDrawablePropertyRetainedBacking : @NO,
            kEAGLDrawablePropertyColorFormat : kEAGLColorFormatRGBA8,
        };
#pragma clang diagnostic pop
    }
    return self;
}

@end

@implementation Ps2MetalRenderView

+ (Class)layerClass
{
    return [CAMetalLayer class];
}

- (Ps2Renderer)renderer
{
    return Ps2RendererVulkan;
}

@end

#pragma mark - Bridge

@implementation Ps2Bridge

+ (void)setDataDirectory:(NSString*)path
{
    [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    ps2::set_data_directory(path.fileSystemRepresentation);
}

+ (NSString*)dataDirectory
{
    return [NSString stringWithUTF8String:ps2::data_directory().c_str()];
}

+ (BOOL)vulkanAvailable
{
#if defined(HAS_GSH_VULKAN)
    return YES;
#else
    return NO;
#endif
}

+ (NSArray<NSString*>*)supportedExtensions
{
    // Mirrors DiskUtils::GetSupportedExtensions(), plus PS2 executables.
    return @[ @"iso", @"chd", @"cso", @"isz", @"mds", @"cue", @"elf" ];
}

+ (BOOL)isBootableAtPath:(NSString*)path
{
    return ps2::is_bootable(path.fileSystemRepresentation);
}

+ (nullable NSString*)discIdAtPath:(NSString*)path
{
    auto id = ps2::disc_id(path.fileSystemRepresentation);
    return id.empty() ? nil : [NSString stringWithUTF8String:id.c_str()];
}

+ (Ps2BootResult)bootPath:(NSString*)path
                   inView:(Ps2RenderView*)view
                    audio:(BOOL)audio
                    error:(NSString* _Nullable* _Nullable)error
{
    ps2::Session::Options options;
    options.path = path.fileSystemRepresentation;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if([view.layer isKindOfClass:[CAEAGLLayer class]])
    {
        options.gs = CGSH_OpenGLiOS::GetFactoryFunction((CAEAGLLayer*)view.layer);
    }
#pragma clang diagnostic pop
#if defined(HAS_GSH_VULKAN)
    else if([view.layer isKindOfClass:[CAMetalLayer class]])
    {
        options.gs = CGSH_VulkaniOS::GetFactoryFunction((CAMetalLayer*)view.layer);
    }
#endif
    if(!options.gs)
    {
        return Ps2BootResultNoRenderer;
    }
    if(audio)
    {
        options.sound = &CSH_OpenAL::HandlerFactory;
    }

    std::string message;
    auto result = ps2::Session::shared().boot(options, &message);
    if(error != nullptr && !message.empty())
    {
        *error = [NSString stringWithUTF8String:message.c_str()];
    }
    return static_cast<Ps2BootResult>(result);
}

+ (void)stop
{
    ps2::Session::shared().stop();
}

+ (void)pause
{
    ps2::Session::shared().pause();
}

+ (void)resume
{
    ps2::Session::shared().resume();
}

+ (BOOL)isRunning
{
    return ps2::Session::shared().running();
}

+ (BOOL)isPaused
{
    return ps2::Session::shared().paused();
}

+ (void)setButton:(Ps2Button)button pressed:(BOOL)pressed
{
    ps2::Session::shared().set_button(static_cast<int>(button), pressed);
}

+ (void)setAxis:(Ps2Button)axis value:(float)value
{
    ps2::Session::shared().set_axis(static_cast<int>(axis), value);
}

+ (BOOL)saveStateToSlot:(NSInteger)slot
{
    return ps2::Session::shared().save_state(static_cast<int>(slot));
}

+ (BOOL)loadStateFromSlot:(NSInteger)slot
{
    return ps2::Session::shared().load_state(static_cast<int>(slot));
}

+ (BOOL)hasStateInSlot:(NSInteger)slot
{
    return ps2::Session::shared().has_state(static_cast<int>(slot));
}

+ (NSUInteger)takeFrameCount
{
    return ps2::Session::shared().take_frame_count();
}

+ (NSString*)jitSummary
{
    auto stats = ps2jit::stats();
    if(stats.unavailable)
    {
        return @"PS2 JIT: Play!'s own pages (ARMSX3's JIT block is not active)";
    }
    return [NSString stringWithFormat:@"PS2 JIT: %zu chunk(s), %zu MiB in ARMSX3's JIT block, %zu functions",
                                      stats.chunks, stats.bytes_reserved >> 20, stats.live_functions];
}

@end
