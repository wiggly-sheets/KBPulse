//
//  KBPAnimator.m
//  KBPulse
//
//  Created by EthanRDoesMC on 10/20/21.
//

#import "KBPAnimator.h"
#import "KBPPulseManager.h"

@implementation KBPAnimator

+(void)setBrightness:(float)brightness withDuration:(int)duration {
    unsigned long long kb = [KBPPulseManager keyboardID];
    [KBPPulseManager.brightnessClient setBrightness:brightness fadeSpeed:duration commit:true forKeyboard:kb];
}

@end
