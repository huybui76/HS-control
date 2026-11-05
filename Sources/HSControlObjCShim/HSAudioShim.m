#import "HSAudioShim.h"

BOOL HSAudioPrepareEngine(AVAudioEngine *engine, NSError **error) {
    if (engine == nil) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.hs.control.audio"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"engine is nil"}];
        }
        return NO;
    }
    @try {
        [engine prepare];
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.hs.control.audio"
                                         code:2
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: exception.reason ?: @"prepare failed",
                                         @"exception": exception.name
                                     }];
        }
        return NO;
    }
}

BOOL HSAudioStartEngine(AVAudioEngine *engine, NSError **error) {
    if (engine == nil) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.hs.control.audio"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"engine is nil"}];
        }
        return NO;
    }
    @try {
        return [engine startAndReturnError:error];
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.hs.control.audio"
                                         code:3
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: exception.reason ?: @"start failed",
                                         @"exception": exception.name
                                     }];
        }
        return NO;
    }
}
