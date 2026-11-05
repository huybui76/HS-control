#import <Foundation/Foundation.h>
#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// AVAudioEngine ném NSException (không phải NSError) khi không có output node.
/// Swift không catch được NSException, nên phải bọc bằng ObjC.
/// Trả về YES nếu thành công; `error` nhận mô tả lỗi nếu thất bại.
BOOL HSAudioPrepareEngine(AVAudioEngine *engine, NSError **error);

/// Gọi `-startAndReturnError:` trong @try/@catch.
BOOL HSAudioStartEngine(AVAudioEngine *engine, NSError **error);

NS_ASSUME_NONNULL_END
