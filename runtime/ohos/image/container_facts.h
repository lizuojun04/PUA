#ifndef DSH_OHOS_IMAGE_CONTAINER_FACTS_H
#define DSH_OHOS_IMAGE_CONTAINER_FACTS_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    DSH_IMAGE_SCAN_OK = 0,
    DSH_IMAGE_SCAN_UNRECOGNIZED,
    DSH_IMAGE_SCAN_TRUNCATED,
    DSH_IMAGE_SCAN_INVALID,
    DSH_IMAGE_SCAN_UNSUPPORTED
} DshImageScanStatus;

typedef enum {
    DSH_IMAGE_FORMAT_UNKNOWN = 0, DSH_IMAGE_PNG, DSH_IMAGE_JPEG,
    DSH_IMAGE_WEBP, DSH_IMAGE_GIF
} DshImageFormat;

enum {
    DSH_IMAGE_K_DIMENSIONS = 1u << 0,
    DSH_IMAGE_K_ALPHA = 1u << 1,
    DSH_IMAGE_K_SAMPLE_BITS = 1u << 2,
    DSH_IMAGE_K_SPACE = 1u << 3,
    DSH_IMAGE_K_METADATA = 1u << 4,
    DSH_IMAGE_K_ORIENTATION = 1u << 5,
    DSH_IMAGE_K_FRAMES = 1u << 6
};
enum {
    DSH_IMAGE_W_EXTENSION = 1u << 0,
    DSH_IMAGE_W_EXIF = 1u << 1,
    DSH_IMAGE_W_ALPHA_HINT = 1u << 2,
    DSH_IMAGE_W_FRAME_SCOPE = 1u << 3
};
enum { DSH_IMAGE_SPACE_UNKNOWN = 0, DSH_IMAGE_SPACE_SRGB_CONVENTION = 1 };

typedef struct {
    DshImageFormat format;
    uint32_t known;
    uint32_t warnings;
    uint32_t width, height, frames;
    uint8_t sample_bits;
    uint8_t alpha;
    uint8_t space;
    uint8_t metadata;
    uint8_t orientation;
    uint8_t complete;
    uint8_t output_subset;
} DshImageContainerFacts;

DshImageScanStatus dsh_image_scan_container(const uint8_t *data, size_t length,
                                         DshImageContainerFacts *out);
#ifdef __cplusplus
}
#endif
#endif
