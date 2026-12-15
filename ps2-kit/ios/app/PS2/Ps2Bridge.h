// SPDX-License-Identifier: GPL-2.0-only
// The PS2 side of ARMSX3: Play!'s emulator core behind an Objective-C face that Swift can call.

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Same order as Play!'s PS2::CControllerInfo::BUTTON, so the raw value is the core's index.
typedef NS_ENUM(NSInteger, Ps2Button) {
    Ps2ButtonLeftX NS_SWIFT_NAME(leftX) = 0,
    Ps2ButtonLeftY NS_SWIFT_NAME(leftY),
    Ps2ButtonRightX NS_SWIFT_NAME(rightX),
    Ps2ButtonRightY NS_SWIFT_NAME(rightY),
    Ps2ButtonUp NS_SWIFT_NAME(up),
    Ps2ButtonDown NS_SWIFT_NAME(down),
    Ps2ButtonLeft NS_SWIFT_NAME(left),
    Ps2ButtonRight NS_SWIFT_NAME(right),
    Ps2ButtonSelect NS_SWIFT_NAME(select),
    Ps2ButtonStart NS_SWIFT_NAME(start),
    Ps2ButtonSquare NS_SWIFT_NAME(square),
    Ps2ButtonTriangle NS_SWIFT_NAME(triangle),
    Ps2ButtonCircle NS_SWIFT_NAME(circle),
    Ps2ButtonCross NS_SWIFT_NAME(cross),
    Ps2ButtonL1 NS_SWIFT_NAME(l1),
    Ps2ButtonL2 NS_SWIFT_NAME(l2),
    Ps2ButtonL3 NS_SWIFT_NAME(l3),
    Ps2ButtonR1 NS_SWIFT_NAME(r1),
    Ps2ButtonR2 NS_SWIFT_NAME(r2),
    Ps2ButtonR3 NS_SWIFT_NAME(r3),
};

typedef NS_ENUM(NSInteger, Ps2Renderer) {
    /// Play!'s most tested renderer on iOS.
    Ps2RendererOpenGL NS_SWIFT_NAME(openGL) = 0,
    /// Play!'s Vulkan renderer on MoltenVK, the same MoltenVK ARMSX3 ships for PS3 games.
    Ps2RendererVulkan NS_SWIFT_NAME(vulkan) = 1,
};

typedef NS_ENUM(NSInteger, Ps2BootResult) {
    Ps2BootResultOK NS_SWIFT_NAME(ok) = 0,
    Ps2BootResultAlreadyRunning NS_SWIFT_NAME(alreadyRunning) = 1,
    Ps2BootResultFileMissing NS_SWIFT_NAME(fileMissing) = 2,
    Ps2BootResultNotBootable NS_SWIFT_NAME(notBootable) = 3,
    Ps2BootResultFailed NS_SWIFT_NAME(failed) = 4,
    Ps2BootResultNoRenderer NS_SWIFT_NAME(noRenderer) = 5,
};

/// The surface a PS2 game draws into. Make it with +viewWithRenderer:, because the layer type depends on the renderer.
@interface Ps2RenderView : UIView
+ (Ps2RenderView*)viewWithRenderer:(Ps2Renderer)renderer NS_SWIFT_NAME(make(renderer:));
@property(nonatomic, readonly) Ps2Renderer renderer;
@end

@interface Ps2Bridge : NSObject

/// Where Play! keeps config, memory cards and save states. Call once at launch, before anything else here.
+ (void)setDataDirectory:(NSString*)path NS_SWIFT_NAME(setDataDirectory(_:));
+ (NSString*)dataDirectory NS_SWIFT_NAME(dataDirectory());

/// False when the core was built without Play!'s Vulkan renderer.
+ (BOOL)vulkanAvailable NS_SWIFT_NAME(vulkanAvailable());

/// Lower-case extensions with no dot: iso, chd, cso, …
+ (NSArray<NSString*>*)supportedExtensions NS_SWIFT_NAME(supportedExtensions());
+ (BOOL)isBootableAtPath:(NSString*)path NS_SWIFT_NAME(isBootable(atPath:));
/// The disc's serial (SLUS-20062), or nil when the file is not a PS2 disc.
+ (nullable NSString*)discIdAtPath:(NSString*)path NS_SWIFT_NAME(discId(atPath:));

/// Boots a disc image or ELF into the view. The view must already be on screen with its final size.
+ (Ps2BootResult)bootPath:(NSString*)path
                   inView:(Ps2RenderView*)view
                    audio:(BOOL)audio
                    error:(NSString* _Nullable* _Nullable)error NS_SWIFT_NAME(boot(path:view:audio:error:));
+ (void)stop NS_SWIFT_NAME(stop());
+ (void)pause NS_SWIFT_NAME(pause());
+ (void)resume NS_SWIFT_NAME(resume());
+ (BOOL)isRunning NS_SWIFT_NAME(isRunning());
+ (BOOL)isPaused NS_SWIFT_NAME(isPaused());

+ (void)setButton:(Ps2Button)button pressed:(BOOL)pressed NS_SWIFT_NAME(setButton(_:pressed:));
/// For the four stick axes; -1 is left or up, 1 is right or down.
+ (void)setAxis:(Ps2Button)axis value:(float)value NS_SWIFT_NAME(setAxis(_:value:));

+ (BOOL)saveStateToSlot:(NSInteger)slot NS_SWIFT_NAME(saveState(slot:));
+ (BOOL)loadStateFromSlot:(NSInteger)slot NS_SWIFT_NAME(loadState(slot:));
+ (BOOL)hasStateInSlot:(NSInteger)slot NS_SWIFT_NAME(hasState(slot:));

/// Frames drawn since the last call; call it once a second for frames per second.
+ (NSUInteger)takeFrameCount NS_SWIFT_NAME(takeFrameCount());

/// One line about where the PS2 JIT puts its code, for the diagnostics screen.
+ (NSString*)jitSummary NS_SWIFT_NAME(jitSummary());

@end

NS_ASSUME_NONNULL_END
