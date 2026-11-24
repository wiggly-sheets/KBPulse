//
//  KBPHapticActuator.h
//  KBPulse
//
//  Private MultitouchSupport bridge. Public NSHapticFeedbackManager is silent
//  for a background app unless a finger is on the trackpad.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface KBPHapticActuator : NSObject

/// Taps every open trackpad actuator. `intensity` scales the waveform and the
/// stock actuation. `frequency` is in kHz and `duration` in milliseconds.
+ (BOOL)tapWithIntensity:(float)intensity frequency:(float)frequency duration:(float)duration;

@end

NS_ASSUME_NONNULL_END
