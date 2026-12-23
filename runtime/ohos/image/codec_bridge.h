#ifndef DSH_OHOS_IMAGE_CODEC_BRIDGE_H
#define DSH_OHOS_IMAGE_CODEC_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DSH_IMAGE_CODEC_ABI 1u
#define DSH_IMAGE_ENCODE_CAP ((size_t)52428800u)

#ifndef DSH_IMAGE_DESTROY_COLORSPACE_GETTER
#define DSH_IMAGE_DESTROY_COLORSPACE_GETTER 1
#endif
#if DSH_IMAGE_DESTROY_COLORSPACE_GETTER != 0 && DSH_IMAGE_DESTROY_COLORSPACE_GETTER != 1
#error "DSH_IMAGE_DESTROY_COLORSPACE_GETTER must be 0 or 1"
#endif

typedef enum {
  DSH_IMAGE_OK = 0,
  DSH_IMAGE_UNAVAILABLE = 1,
  DSH_IMAGE_INVALID = 2,
  DSH_IMAGE_EDGE_LIMIT = 3,
  DSH_IMAGE_PIXEL_LIMIT = 4,
  DSH_IMAGE_TRANSFORM_FAILED = 5,
  DSH_IMAGE_ENCODE_FAILED = 6,
  DSH_IMAGE_CLEANUP_UNCONFIRMED = 7,
  DSH_IMAGE_INTERNAL = 8
} DshImageStatus;

typedef enum {
  DSH_IMAGE_CODEC_FORMAT_UNKNOWN = 0,
  DSH_IMAGE_CODEC_FORMAT_PNG = 1,
  DSH_IMAGE_CODEC_FORMAT_JPEG = 2,
  DSH_IMAGE_CODEC_FORMAT_WEBP = 3,
  DSH_IMAGE_CODEC_FORMAT_GIF = 4
} DshImageCodecFormat;

typedef enum {
  DSH_IMAGE_COLOR_UNKNOWN = 0,
  DSH_IMAGE_COLOR_SRGB = 1,
  DSH_IMAGE_COLOR_OTHER = 2
} DshImageColor;

typedef enum {
  DSH_IMAGE_GETTER_NOT_USED = 0,
  DSH_IMAGE_GETTER_DESTROY = 1,
  DSH_IMAGE_GETTER_BORROW = 2
} DshImageColorGetterPolicy;

enum {
  DSH_IMAGE_FACT_DIMENSIONS = 1u << 0,
  DSH_IMAGE_FACT_FORMAT = 1u << 1,
  DSH_IMAGE_FACT_FRAMES = 1u << 2,
  DSH_IMAGE_FACT_ORIENTATION = 1u << 3,
  DSH_IMAGE_FACT_ALPHA = 1u << 4,
  DSH_IMAGE_FACT_DEPTH = 1u << 5,
  DSH_IMAGE_FACT_COLOR = 1u << 6,
  DSH_IMAGE_FACT_METADATA = 1u << 7,
  DSH_IMAGE_FACT_ALLOCATION = 1u << 8
};

typedef struct {
  uint32_t struct_size;
  uint32_t known;
  uint32_t width;
  uint32_t height;
  uint32_t format;
  uint32_t frame_count;
  uint32_t orientation;
  uint32_t has_alpha;
  uint32_t bit_depth;
  uint32_t color_space;
  uint32_t retained_metadata;
  uint64_t allocation_bytes;
} DshImageFacts;

typedef struct {
  uint32_t struct_size;
  uint32_t max_side;
  uint64_t max_pixels;
} DshImageLimits;

typedef struct {
  uint32_t struct_size;
  uint32_t width;
  uint32_t height;
  uint32_t format;
  uint64_t soft_max_bytes;
} DshImageTarget;

typedef struct {
  int32_t native_status;
  const char* stage;
} DshImageError;

typedef struct DshImageFrame DshImageFrame;

typedef struct {
  uint8_t* data;
  size_t size;
  size_t capacity;
  uint32_t format;
  uint32_t quality;
  DshImageFacts facts;
} DshImageEncoded;

typedef struct {
  uint32_t abi;
  uint32_t struct_size;
  const char* build_id;
  uint32_t fixture_only;
  uint32_t color_getter_policy;

  DshImageStatus (*inspect)(const uint8_t*, size_t,
                            DshImageFacts*, DshImageError*);
  DshImageStatus (*open)(const uint8_t*, size_t, const DshImageLimits*,
                       DshImageFrame**, DshImageFacts* source,
                       DshImageFacts* working, DshImageError*);
  DshImageStatus (*encode)(DshImageFrame*, const DshImageTarget*,
                         DshImageEncoded*, DshImageError*);
  void (*release_encoded)(DshImageEncoded*);
  DshImageStatus (*close)(DshImageFrame**, DshImageError*);
} DshImageBackend;

const DshImageBackend* dsh_image_codec_backend_v1(void);

#ifdef __cplusplus
}
#endif
#endif
