#include <jni.h>
#include <algorithm>
#include <string>
#include <vector>
#include <android/log.h>

// libwebp headers
#include "src/webp/encode.h"
#include "src/webp/mux.h"
#include "src/webp/decode.h"
#include "src/webp/demux.h"
#include "draw_fitted.h"
#include "sticker_encoder.h"

// Define a logging tag
#define LOG_TAG "NativeEncoder"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

/**
 * Fills [config] from a Kotlin WebPConfig. Null fields keep the libwebp defaults.
 */
static bool loadConfig(JNIEnv *env, jobject configJava, WebPConfig *config) {
    if (!WebPConfigInit(config)) {
        LOGE("Failed to initialize WebPConfig.");
        return false;
    }
    jclass configClass = env->GetObjectClass(configJava);

    // --- Helper lambdas to reduce boilerplate for JNI calls ---

    // Helper to update an 'int' field in the C struct from a Java 'Integer'.
    auto updateInt = [&](const char *fieldName, int &targetField) {
        jfieldID fid = env->GetFieldID(configClass, fieldName, "Ljava/lang/Integer;");
        if (fid == nullptr) return; // Field not found, skip.
        jobject fieldObj = env->GetObjectField(configJava, fid);
        if (fieldObj != nullptr) {
            jclass intClass = env->FindClass("java/lang/Integer");
            jmethodID mid = env->GetMethodID(intClass, "intValue", "()I");
            targetField = env->CallIntMethod(fieldObj, mid);
            env->DeleteLocalRef(intClass);
            env->DeleteLocalRef(fieldObj);
        }
    };

    // Helper to update a 'float' field in the C struct from a Java 'Float'.
    auto updateFloat = [&](const char *fieldName, float &targetField) {
        jfieldID fid = env->GetFieldID(configClass, fieldName, "Ljava/lang/Float;");
        if (fid == nullptr) return;
        jobject fieldObj = env->GetObjectField(configJava, fid);
        if (fieldObj != nullptr) {
            jclass floatClass = env->FindClass("java/lang/Float");
            jmethodID mid = env->GetMethodID(floatClass, "floatValue", "()F");
            targetField = env->CallFloatMethod(fieldObj, mid);
            env->DeleteLocalRef(floatClass);
            env->DeleteLocalRef(fieldObj);
        }
    };

    // Helper to update an 'int' field in the C struct from a Java 'Boolean'.
    auto updateBoolean = [&](const char *fieldName, int &targetField) {
        jfieldID fid = env->GetFieldID(configClass, fieldName, "Ljava/lang/Boolean;");
        if (fid == nullptr) return;
        jobject fieldObj = env->GetObjectField(configJava, fid);
        if (fieldObj != nullptr) {
            jclass boolClass = env->FindClass("java/lang/Boolean");
            jmethodID mid = env->GetMethodID(boolClass, "booleanValue", "()Z");
            // Assigns 1 for true, 0 for false.
            targetField = env->CallBooleanMethod(fieldObj, mid);
            env->DeleteLocalRef(boolClass);
            env->DeleteLocalRef(fieldObj);
        }
    };

    // Helper to update an enum field in the C struct from a Java Enum.
    // ⚠️ IMPORTANT: Replace "Lcom/yourpackage/WebPImageHint;" with the correct path to your enum class.
    const char *webPImageHintSignature = "Lde/loicezt/stickers/video/WebPImageHint;";
    auto updateEnum = [&](const char *fieldName, WebPImageHint &targetField) {
        jfieldID fid = env->GetFieldID(configClass, fieldName, webPImageHintSignature);
        if (fid == nullptr) return;
        jobject fieldObj = env->GetObjectField(configJava, fid);
        if (fieldObj != nullptr) {
            jclass enumClass = env->GetObjectClass(fieldObj);
            jmethodID mid = env->GetMethodID(enumClass, "ordinal", "()I");
            // Get the enum's ordinal value and cast it to the C enum type.
            targetField = static_cast<WebPImageHint>(env->CallIntMethod(fieldObj, mid));
            env->DeleteLocalRef(enumClass);
            env->DeleteLocalRef(fieldObj);
        }
    };


    // --- Map and Update Each Field ---
    // The first argument is the Kotlin field name (camelCase).
    // The second argument is a reference to the C struct field (snake_case).

    updateBoolean("lossless", config->lossless);
    updateFloat("quality", config->quality);
    updateInt("method", config->method);
    updateEnum("imageHint", config->image_hint);
    updateInt("targetSize", config->target_size);
    updateFloat("targetPSNR", config->target_PSNR);
    updateInt("segments", config->segments);
    updateInt("snsStrength", config->sns_strength);
    updateInt("filterStrength", config->filter_strength);
    updateInt("filterSharpness", config->filter_sharpness);
    updateInt("filterType", config->filter_type);
    updateInt("autofilter", config->autofilter);
    updateInt("alphaCompression", config->alpha_compression);
    updateInt("alphaFiltering", config->alpha_filtering);
    updateInt("alphaQuality", config->alpha_quality);
    updateInt("pass", config->pass);
    updateInt("showCompressed", config->show_compressed);
    updateInt("preprocessing", config->preprocessing);
    updateInt("partitions", config->partitions);
    updateInt("partitionLimit", config->partition_limit);
    updateInt("emulateJpegSize", config->emulate_jpeg_size);
    updateInt("threadLevel", config->thread_level);
    updateInt("lowMemory", config->low_memory);
    updateInt("nearLossless", config->near_lossless);
    updateInt("exact", config->exact);

    // Clean up the local reference to the class object.
    env->DeleteLocalRef(configClass);

    if (!WebPValidateConfig(config)) {
        LOGE("Invalid config");
        return false;
    }
    return true;
}

extern "C" {


/**
 * Reads a WebP file's raw byte data to get its width and height.
 */
JNIEXPORT jintArray JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeGetInfo(
        JNIEnv *env,
        jobject /* this */,
        jbyteArray data) {

    // Get a pointer to the raw byte data from the Java byte array
    jbyte *bytes = env->GetByteArrayElements(data, NULL);
    if (bytes == nullptr) {
        LOGE("nativeGetInfo: Could not get byte array elements.");
        return nullptr;
    }
    size_t size = env->GetArrayLength(data);

    int width = 0;
    int height = 0;

    // Use WebPGetInfo to parse the header without decoding the whole image
    if (!WebPGetInfo(reinterpret_cast<const uint8_t *>(bytes), size, &width, &height)) {
        env->ReleaseByteArrayElements(data, bytes, JNI_ABORT);
        LOGE("nativeGetInfo: WebPGetInfo failed. Invalid WebP data.");
        return nullptr;
    }

    // Release the C-style array without copying back changes
    env->ReleaseByteArrayElements(data, bytes, JNI_ABORT);

    // Create a new Java integer array to return the dimensions
    jintArray result = env->NewIntArray(2);
    if (result == nullptr) {
        LOGE("nativeGetInfo: Could not create new int array.");
        return nullptr;
    }

    jint info[2] = {width, height};
    env->SetIntArrayRegion(result, 0, 2, info);

    return result;
}

/**
 * Decodes WebP raw byte data into a pre-allocated direct ByteBuffer as RGBA.
 */
JNIEXPORT jboolean JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeDecode(
        JNIEnv *env,
        jobject /* this */,
        jbyteArray data,
        jobject out_buffer,
        jint stride) {

    // Get a pointer to the input WebP file data
    jbyte *in_bytes = env->GetByteArrayElements(data, NULL);
    if (in_bytes == nullptr) {
        LOGE("nativeDecode: Could not get byte array elements.");
        return JNI_FALSE;
    }
    size_t in_size = env->GetArrayLength(data);

    // Get a direct pointer to the output ByteBuffer's memory
    auto *out_pixels = static_cast<uint8_t *>(env->GetDirectBufferAddress(out_buffer));
    if (out_pixels == nullptr) {
        env->ReleaseByteArrayElements(data, in_bytes, JNI_ABORT);
        LOGE("nativeDecode: Could not get direct buffer address for output.");
        return JNI_FALSE;
    }
    size_t out_size = env->GetDirectBufferCapacity(out_buffer);

    // Decode the WebP data directly into the provided RGBA buffer
    uint8_t *decoded_data = WebPDecodeRGBAInto(
            reinterpret_cast<const uint8_t *>(in_bytes),
            in_size,
            out_pixels,
            out_size,
            stride);

    // Clean up the input array reference
    env->ReleaseByteArrayElements(data, in_bytes, JNI_ABORT);

    if (decoded_data == nullptr) {
        LOGE("nativeDecode: WebPDecodeRGBAInto failed.");
        return JNI_FALSE;
    }

    return JNI_TRUE;
}

JNIEXPORT jlong JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeNewEncoder(JNIEnv *, jobject) {
    return reinterpret_cast<jlong>(new StickerEncoder());
}

/** Adds a frame of 512x512 premultiplied RGBA pixels, shown from [timeMs]. */
JNIEXPORT void JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeAddFrame(
        JNIEnv *env, jobject, jlong encoder, jobject pixels, jint timeMs) {
    const auto *rgba = static_cast<const uint8_t *>(env->GetDirectBufferAddress(pixels));
    if (rgba == nullptr || env->GetDirectBufferCapacity(pixels) < kStickerSize * kStickerSize * 4) {
        LOGE("nativeAddFrame: Invalid pixel buffer.");
        return;
    }
    reinterpret_cast<StickerEncoder *>(encoder)->add(rgba, timeMs);
}

/** [state] is a direct buffer with a TaskState. */
JNIEXPORT jbyteArray JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeEncode(
        JNIEnv *env, jobject, jlong encoder, jint maxBytes, jobject state) {
    auto *task = static_cast<TaskState *>(env->GetDirectBufferAddress(state));
    const auto webp = reinterpret_cast<StickerEncoder *>(encoder)->encode(-1, maxBytes, task);
    if (webp.empty()) return nullptr;
    jbyteArray result = env->NewByteArray(static_cast<jsize>(webp.size()));
    if (result != nullptr) {
        env->SetByteArrayRegion(result, 0, static_cast<jsize>(webp.size()),
                                reinterpret_cast<const jbyte *>(webp.data()));
    }
    return result;
}

JNIEXPORT void JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeDeleteEncoder(JNIEnv *, jobject, jlong encoder) {
    delete reinterpret_cast<StickerEncoder *>(encoder);
}

const char *getWebPErrorString(int error_code) {
    switch (error_code) {
        case VP8_ENC_OK:
            return "OK";
        case VP8_ENC_ERROR_OUT_OF_MEMORY:
            return "OUT_OF_MEMORY";
        case VP8_ENC_ERROR_BITSTREAM_OUT_OF_MEMORY:
            return "BITSTREAM_OUT_OF_MEMORY";
        case VP8_ENC_ERROR_NULL_PARAMETER:
            return "NULL_PARAMETER";
        case VP8_ENC_ERROR_INVALID_CONFIGURATION:
            return "INVALID_CONFIGURATION";
        case VP8_ENC_ERROR_BAD_DIMENSION:
            return "BAD_DIMENSION";
        case VP8_ENC_ERROR_PARTITION0_OVERFLOW:
            return "PARTITION0_OVERFLOW";
        case VP8_ENC_ERROR_PARTITION_OVERFLOW:
            return "PARTITION_OVERFLOW";
        case VP8_ENC_ERROR_BAD_WRITE:
            return "BAD_WRITE";
        case VP8_ENC_ERROR_FILE_TOO_BIG:
            return "FILE_TOO_BIG";
        case VP8_ENC_ERROR_USER_ABORT:
            return "USER_ABORT";
        default:
            return "UNKNOWN_ERROR";
    }
}


/**
 * Encodes a single straight-alpha RGBA image to a still WebP.
 * @return The WebP bytes, or null on failure.
 */
JNIEXPORT jbyteArray JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeEncodeStill(
        JNIEnv *env,
        jobject /* this */,
        jbyteArray rgba,
        jint width,
        jint height,
        jobject configJava) {

    WebPConfig config;
    if (!loadConfig(env, configJava, &config)) return nullptr;

    if (env->GetArrayLength(rgba) < width * height * 4) {
        LOGE("nativeEncodeStill: Pixel buffer too small for %dx%d.", width, height);
        return nullptr;
    }

    WebPPicture pic;
    if (!WebPPictureInit(&pic)) {
        LOGE("nativeEncodeStill: Failed to init WebPPicture");
        return nullptr;
    }
    pic.width = width;
    pic.height = height;
    pic.use_argb = 1;

    jbyte *pixels = env->GetByteArrayElements(rgba, nullptr);
    if (pixels == nullptr) return nullptr;
    int imported = WebPPictureImportRGBA(&pic, reinterpret_cast<const uint8_t *>(pixels), width * 4);
    env->ReleaseByteArrayElements(rgba, pixels, JNI_ABORT);
    if (!imported) {
        LOGE("nativeEncodeStill: Failed to import pixels");
        WebPPictureFree(&pic);
        return nullptr;
    }

    WebPMemoryWriter writer;
    WebPMemoryWriterInit(&writer);
    pic.writer = WebPMemoryWrite;
    pic.custom_ptr = &writer;

    jbyteArray result = nullptr;
    if (WebPEncode(&config, &pic)) {
        result = env->NewByteArray(static_cast<jsize>(writer.size));
        env->SetByteArrayRegion(result, 0, static_cast<jsize>(writer.size),
                                reinterpret_cast<const jbyte *>(writer.mem));
    } else {
        LOGE("nativeEncodeStill: WebPEncode failed. Error: %s (%d)",
             getWebPErrorString(pic.error_code), pic.error_code);
    }

    WebPMemoryWriterClear(&writer);
    WebPPictureFree(&pic);
    return result;
}

/**
 * Re-encodes an animated WebP scaled to [size]x[size], to be decoded as fast as possible.
 * @return The WebP bytes, or null if the image isn't animated or on failure.
 */
JNIEXPORT jbyteArray JNICALL
Java_de_loicezt_stickers_video_LibWebP_nativeCreatePreview(
        JNIEnv *env,
        jobject /* this */,
        jbyteArray webp,
        jint size) {

    WebPConfig config;
    if (!WebPConfigInit(&config)) return nullptr;
    config.quality = 45;
    config.method = 1;
    // Both make decoding a lot faster.
    config.filter_strength = 0;
    config.alpha_quality = 30;

    jbyte *bytes = env->GetByteArrayElements(webp, nullptr);
    if (bytes == nullptr) return nullptr;
    WebPData data = {reinterpret_cast<const uint8_t *>(bytes),
                     static_cast<size_t>(env->GetArrayLength(webp))};

    WebPAnimDecoderOptions options;
    WebPAnimDecoderOptionsInit(&options);
    options.color_mode = MODE_rgbA; // Premultiplied, to be scaled
    WebPAnimDecoder *decoder = WebPAnimDecoderNew(&data, &options);
    WebPAnimInfo info;
    std::vector<uint8_t> scaled(static_cast<size_t>(size) * size * 4);
    WebPAnimEncoder *encoder = nullptr;
    if (decoder != nullptr && WebPAnimDecoderGetInfo(decoder, &info) && info.frame_count > 1) {
        encoder = WebPAnimEncoderNew(size, size, nullptr);
    }

    bool ok = encoder != nullptr;
    int start = 0; // Of the current frame
    while (ok && WebPAnimDecoderHasMoreFrames(decoder)) {
        uint8_t *pixels;
        int end;
        WebPPicture pic;
        if (!WebPAnimDecoderGetNext(decoder, &pixels, &end) || !WebPPictureInit(&pic)) {
            ok = false;
            break;
        }
        // A lot faster than WebPPictureRescale.
        drawFitted(pixels, static_cast<int>(info.canvas_width), static_cast<int>(info.canvas_height), scaled.data(),
                   size, size * 4);
        for (size_t i = 0; i < scaled.size(); i += 4) {
            const int alpha = scaled[i + 3];
            if (alpha == 0 || alpha == 255) continue;
            for (int c = 0; c < 3; c++) scaled[i + c] = std::min(scaled[i + c] * 255 / alpha, 255);
        }
        pic.width = size;
        pic.height = size;
        pic.use_argb = 1;
        ok = WebPPictureImportRGBA(&pic, scaled.data(), size * 4)
             && WebPAnimEncoderAdd(encoder, &pic, start, &config);
        WebPPictureFree(&pic);
        start = end;
    }

    jbyteArray result = nullptr;
    WebPData output;
    WebPDataInit(&output);
    if (ok
        && WebPAnimEncoderAdd(encoder, nullptr, start, nullptr)
        && WebPAnimEncoderAssemble(encoder, &output)) {
        result = env->NewByteArray(static_cast<jsize>(output.size));
        if (result != nullptr) {
            env->SetByteArrayRegion(result, 0, static_cast<jsize>(output.size),
                                    reinterpret_cast<const jbyte *>(output.bytes));
        }
    } else if (encoder != nullptr) {
        LOGE("nativeCreatePreview failed: %s", WebPAnimEncoderGetError(encoder));
    }

    WebPDataClear(&output);
    WebPAnimEncoderDelete(encoder);
    WebPAnimDecoderDelete(decoder);
    env->ReleaseByteArrayElements(webp, bytes, JNI_ABORT);
    return result;
}

} // extern "C"