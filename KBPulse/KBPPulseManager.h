//
//  KBPPulseManager.h
//  KBPulse
//
//  Created by EthanRDoesMC on 10/20/21.
//

#import <Foundation/Foundation.h>
#import "KeyboardBrightnessClient.h"
#import "OSDManager.h"

NS_ASSUME_NONNULL_BEGIN

@interface KBPPulseManager : NSObject
+(void)loadPrivateFrameworks;
+(void)modifyBacklightSettings;
+(void)configure;
+(KeyboardBrightnessClient *)brightnessClient;
+(void)restoreBacklightSettings;
/// Restores settings left modified by a previous run that did not quit
/// cleanly. Does nothing while the process that owns the snapshot is alive.
+(void)restoreOrphanedSettings;
+(unsigned long long)keyboardID;
@end

NS_ASSUME_NONNULL_END
