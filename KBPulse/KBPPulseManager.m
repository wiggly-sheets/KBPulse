//
//  KBPPulseManager.m
//  KBPulse
//
//  Created by EthanRDoesMC on 10/20/21.
//

#import "KBPPulseManager.h"
#import "KBPAnimator.h"
#import <errno.h>
#import <signal.h>

static NSString * const KBPHasSavedSettingsKey = @"KBPulseHasSavedBacklightSettings";
static NSString * const KBPSavedIdleDimTimeKey = @"KBPulseSavedIdleDimTime";
static NSString * const KBPSavedAutoBrightnessKey = @"KBPulseSavedAutoBrightness";
static NSString * const KBPSavedBrightnessKey = @"KBPulseSavedBrightness";
static NSString * const KBPSavedOwnerPIDKey = @"KBPulseSavedBacklightOwnerPID";

@interface KBPPulseManager ()
/// Singleton storage, private to this file; no external callers.
+(KBPPulseManager *)sharedManager;
@property (nonatomic, strong) KeyboardBrightnessClient *brightnessClient;
@property (nonatomic) double savedIdleDimTime;
@property (nonatomic) BOOL savedAutoBrightness;
@property (nonatomic) float savedBrightness;
/// True only while KBPulse is actively holding the user's original settings.
@property (nonatomic) BOOL hasSavedSettings;
/// True while those originals were adopted from another live process's
/// persisted snapshot instead of read from the hardware.
@property (nonatomic) BOOL savedSettingsAdopted;
-(void)applySavedSettingsForKeyboard:(unsigned long long)kb;
-(void)persistSavedSettings;
-(BOOL)loadPersistedSavedSettings;
-(void)clearPersistedSavedSettings;
-(BOOL)persistedSnapshotHasLiveForeignOwner;
+(NSUserDefaults *)savedSettingsDefaults;
@end

@implementation KBPPulseManager

+ (KBPPulseManager *)sharedManager {
    static KBPPulseManager *sharedManager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedManager = [[self alloc] init];
    });
    return sharedManager;
}

+(void)loadPrivateFrameworks {
    [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/CoreBrightness.framework"] load];
    [KBPPulseManager.sharedManager setBrightnessClient:[[NSClassFromString(@"KeyboardBrightnessClient") alloc] init]];
    [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/OSD.framework"] load];
}

+(void)modifyBacklightSettings {
    if (KBPPulseManager.brightnessClient == nil) return;
    KBPPulseManager *manager = KBPPulseManager.sharedManager;
    if (!manager.hasSavedSettings) {
        // Another live process owns the persisted originals. Capturing the
        // current brightness now would replace them with its animation
        // output, so adopt its originals instead; they are persisted under
        // our PID below once that process exits.
        if ([manager persistedSnapshotHasLiveForeignOwner] && [manager loadPersistedSavedSettings]) {
            manager.savedSettingsAdopted = YES;
        } else {
            unsigned long long kb = [self keyboardID];
            // Save the current values so restore can put them back exactly.
            manager.savedBrightness = [KBPPulseManager.brightnessClient brightnessForKeyboard:kb];
            manager.savedIdleDimTime = [KBPPulseManager.brightnessClient idleDimTimeForKeyboard:kb];
            manager.savedAutoBrightness = [KBPPulseManager.brightnessClient isAutoBrightnessEnabledForKeyboard:kb];
            manager.hasSavedSettings = YES;
            [manager persistSavedSettings];
        }
    } else if (!manager.savedSettingsAdopted) {
        // Never overwrite the originals once we have taken control. This can
        // be called again after a transient stop, and the values on disk at
        // that point are KBPulse's, not the user's.
        return;
    }
    if (manager.savedSettingsAdopted) {
        // The other process still holds the keyboard and the snapshot; it
        // restores the originals itself, so touch neither.
        if ([manager persistedSnapshotHasLiveForeignOwner]) return;
        // Ownership is free: keep the adopted originals under our PID
        // instead of reading back our own animation output.
        manager.savedSettingsAdopted = NO;
        [manager persistSavedSettings];
    }
    unsigned long long kb = [self keyboardID];
    [KBPPulseManager.brightnessClient setIdleDimTime:0 forKeyboard:kb];
    [KBPPulseManager.brightnessClient enableAutoBrightness:false forKeyboard:kb];
}

+(unsigned long long)keyboardID {
    // Cache only a successfully queried ID: reactive mode calls this up
    // to 60 times per second, and -copyKeyboardBacklightIDs allocates on
    // every call. A nil client on the first call must not pin the
    // fallback ID for the life of the process, so retry until a query
    // succeeds. @synchronized keeps concurrent callers to one query.
    static unsigned long long cachedID = 0;
    static BOOL hasCachedID = NO;
    @synchronized(self) {
        if (hasCachedID) return cachedID;
        // Prefer the built-in keyboard (ID 1) when present; otherwise fall
        // back to the first reported backlight ID (e.g. an external Magic
        // Keyboard); else 1.
        id ids = [KBPPulseManager.brightnessClient copyKeyboardBacklightIDs];
        unsigned long long resolvedID = 1;
        BOOL querySucceeded = NO;
        if ([ids isKindOfClass:[NSArray class]] && ((NSArray *)ids).count > 0) {
            querySucceeded = YES;
            for (id entry in (NSArray *)ids) {
                if ([entry isKindOfClass:[NSNumber class]] && [entry unsignedLongLongValue] == 1) {
                    resolvedID = 1;
                    cachedID = resolvedID;
                    hasCachedID = YES;
                    return cachedID;
                }
            }
            id first = ((NSArray *)ids)[0];
            if ([first isKindOfClass:[NSNumber class]]) {
                resolvedID = [first unsignedLongLongValue];
            } else {
                querySucceeded = NO;
            }
        }
        if (querySucceeded) {
            cachedID = resolvedID;
            hasCachedID = YES;
        }
        return querySucceeded ? resolvedID : 1;
    }
}

+(void)showBezel {
    // Cast: our own +sharedManager would otherwise be picked for the receiver type.
    [((OSDManager *)[NSClassFromString(@"OSDManager") sharedManager]) showImage:11 onDisplayID:1 priority:1 msecUntilFade:1000 withText:@"KBPulse"];
}

+(void)restoreBacklightSettings {
    if (KBPPulseManager.brightnessClient == nil) return;
    KBPPulseManager *manager = KBPPulseManager.sharedManager;
    // Nothing was changed: leave the keyboard exactly as it is. This matters
    // when the engine starts disabled, or when KBPulse was launched only to
    // show its menu.
    if (!manager.hasSavedSettings) return;

    [manager applySavedSettingsForKeyboard:[self keyboardID]];

    manager.hasSavedSettings = NO;
    manager.savedSettingsAdopted = NO;
    // Keep originals another live process still owns.
    if (![manager persistedSnapshotHasLiveForeignOwner]) {
        [manager clearPersistedSavedSettings];
    }
}

/// Puts the keyboard back the way the user left it: the ambient
/// (auto-brightness) toggle, the brightness level, and the idle-dim timeout.
-(void)applySavedSettingsForKeyboard:(unsigned long long)kb {
    [KBPPulseManager.brightnessClient enableAutoBrightness:self.savedAutoBrightness forKeyboard:kb];
    [KBPPulseManager.brightnessClient setBrightness:self.savedBrightness fadeSpeed:350 commit:true forKeyboard:kb];
    [KBPPulseManager.brightnessClient setIdleDimTime:self.savedIdleDimTime forKeyboard:kb];
}

+(void)restoreOrphanedSettings {
    if (KBPPulseManager.brightnessClient == nil) return;
    KBPPulseManager *manager = KBPPulseManager.sharedManager;
    // The owner is still running: the snapshot is not orphaned, and that
    // process still holds the originals in memory. Restoring or clearing it
    // here would corrupt both copies.
    if ([manager persistedSnapshotHasLiveForeignOwner]) return;
    if (![manager loadPersistedSavedSettings]) return;
    [manager applySavedSettingsForKeyboard:[self keyboardID]];
    manager.hasSavedSettings = NO;
    manager.savedSettingsAdopted = NO;
    [manager clearPersistedSavedSettings];
}

// MARK: - Persisted originals
//
// Saving the originals to UserDefaults means a crash, force-quit, or logout
// cannot leave idle dimming disabled forever: the next launch restores them
// before taking control again.

+ (NSUserDefaults *)savedSettingsDefaults {
    // A suite domain is shared by the app and the CLI regardless of which
    // bundle (if any) is hosting the process.
    static NSUserDefaults *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.ethanrdoesmc.kbpulseapp"];
    });
    return defaults ?: NSUserDefaults.standardUserDefaults;
}

-(void)persistSavedSettings {
    NSUserDefaults *defaults = [KBPPulseManager savedSettingsDefaults];
    [defaults setBool:self.savedAutoBrightness forKey:KBPSavedAutoBrightnessKey];
    [defaults setDouble:self.savedIdleDimTime forKey:KBPSavedIdleDimTimeKey];
    [defaults setDouble:self.savedBrightness forKey:KBPSavedBrightnessKey];
    // The owner lets the next process tell a crashed run (restore it) from
    // one that still holds the originals (leave it alone).
    [defaults setInteger:(NSInteger)NSProcessInfo.processInfo.processIdentifier forKey:KBPSavedOwnerPIDKey];
    [defaults setBool:YES forKey:KBPHasSavedSettingsKey];
}

-(BOOL)loadPersistedSavedSettings {
    NSUserDefaults *defaults = [KBPPulseManager savedSettingsDefaults];
    if (![defaults boolForKey:KBPHasSavedSettingsKey]) return NO;
    self.savedAutoBrightness = [defaults boolForKey:KBPSavedAutoBrightnessKey];
    self.savedIdleDimTime = [defaults doubleForKey:KBPSavedIdleDimTimeKey];
    self.savedBrightness = (float)[defaults doubleForKey:KBPSavedBrightnessKey];
    self.hasSavedSettings = YES;
    return YES;
}

-(void)clearPersistedSavedSettings {
    NSUserDefaults *defaults = [KBPPulseManager savedSettingsDefaults];
    [defaults removeObjectForKey:KBPHasSavedSettingsKey];
    [defaults removeObjectForKey:KBPSavedOwnerPIDKey];
    [defaults removeObjectForKey:KBPSavedAutoBrightnessKey];
    [defaults removeObjectForKey:KBPSavedIdleDimTimeKey];
    [defaults removeObjectForKey:KBPSavedBrightnessKey];
}

/// True when the persisted snapshot is owned by a process that is still
/// running and is not this one.
-(BOOL)persistedSnapshotHasLiveForeignOwner {
    NSUserDefaults *defaults = [KBPPulseManager savedSettingsDefaults];
    if (![defaults boolForKey:KBPHasSavedSettingsKey]) return NO;
    NSInteger ownerPID = [defaults integerForKey:KBPSavedOwnerPIDKey];
    // Snapshots written before the owner field existed have no owner to
    // protect; treat them as orphaned, exactly like earlier versions did.
    if (ownerPID <= 0) return NO;
    if (ownerPID == (NSInteger)NSProcessInfo.processInfo.processIdentifier) return NO;
    // kill(pid, 0) succeeds while the process exists; EPERM means it exists
    // under another user.
    if (kill((pid_t)ownerPID, 0) == 0) return YES;
    return errno == EPERM;
}

+(void)configure {
    [self loadPrivateFrameworks];
    // Recover originals from a previous crash before overwriting the saved
    // snapshot with KBPulse's current (modified) values.
    [self restoreOrphanedSettings];
    [self modifyBacklightSettings];
    [self showBezel];
}

+(KeyboardBrightnessClient *)brightnessClient {
    return [KBPPulseManager.sharedManager brightnessClient];
}

@end