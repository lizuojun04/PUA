#include <flutter_linux/flutter_linux.h>
#include <gst/app/gstappsink.h>
#include <map>
#include <memory>

// The streaming thread publishes samples. Flutter's raster thread keeps the
// last mapping alive until the next copy_pixels callback.
struct VideoTexture {
  FlPixelBufferTexture parent;
  GMutex lock;
  GstSample* latest;
  GstSample* shown;
  GstMapInfo map;
};
using VideoTextureClass = FlPixelBufferTextureClass;
G_DEFINE_TYPE(VideoTexture, video_texture, fl_pixel_buffer_texture_get_type())

static void release_image(VideoTexture* t) {
  if (!t->shown) return;
  gst_buffer_unmap(gst_sample_get_buffer(t->shown), &t->map);
  g_clear_pointer(&t->shown, gst_sample_unref);
}

static gboolean copy_pixels(FlPixelBufferTexture* texture, const uint8_t** pixels,
                            uint32_t* width, uint32_t* height, GError**) {
  auto* t = reinterpret_cast<VideoTexture*>(texture);
  release_image(t);
  g_mutex_lock(&t->lock);
  if (t->latest) t->shown = gst_sample_ref(t->latest);
  g_mutex_unlock(&t->lock);
  if (!t->shown) return FALSE;
  gint w, h;
  auto* caps = gst_caps_get_structure(gst_sample_get_caps(t->shown), 0);
  if (!gst_structure_get_int(caps, "width", &w) ||
      !gst_structure_get_int(caps, "height", &h) ||
      !gst_buffer_map(gst_sample_get_buffer(t->shown), &t->map, GST_MAP_READ)) {
    g_clear_pointer(&t->shown, gst_sample_unref);
    return FALSE;
  }
  *width = w;
  *height = h;
  *pixels = t->map.data;
  return t->map.size >= static_cast<gsize>(w) * h * 4;
}

static void video_texture_init(VideoTexture* t) { g_mutex_init(&t->lock); }

static void video_texture_class_init(VideoTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = copy_pixels;
  G_OBJECT_CLASS(klass)->finalize = [](GObject* object) {
    auto* t = reinterpret_cast<VideoTexture*>(object);
    release_image(t);
    g_clear_pointer(&t->latest, gst_sample_unref);
    g_mutex_clear(&t->lock);
    G_OBJECT_CLASS(video_texture_parent_class)->finalize(object);
  };
}

static void fail(FlMethodCall* call, const char* code = "unsupported") {
  fl_method_call_respond_error(call, code, nullptr, nullptr, nullptr);
}

static void number(FlValue* map, const char* key, gint64 value) {
  fl_value_set_string_take(map, key, fl_value_new_int(value));
}

struct Player;
struct Players {
  FlTextureRegistrar* registrar;
  std::map<gint64, std::unique_ptr<Player>> items;
};

struct Player {
  Players* owner;
  VideoTexture* texture;
  GstElement* pipeline;
  FlMethodCall* opening;
  guint watch = 0;
  gint64 id;
  bool audio;
  bool ended = false;
  bool error = false;
  double rate = 1;

  Player(Players* group, FlMethodCall* call, bool sound)
      : owner(group),
        texture(static_cast<VideoTexture*>(g_object_new(video_texture_get_type(), nullptr))),
        pipeline(gst_element_factory_make("playbin", nullptr)),
        opening(FL_METHOD_CALL(g_object_ref(call))), audio(sound) {
    fl_texture_registrar_register_texture(owner->registrar, FL_TEXTURE(texture));
    id = fl_texture_get_id(FL_TEXTURE(texture));
  }

  ~Player() {
    if (watch) g_source_remove(watch);
    if (pipeline) {
      gst_element_set_state(pipeline, GST_STATE_NULL);
      gst_object_unref(pipeline);
    }
    fl_texture_registrar_unregister_texture(owner->registrar, FL_TEXTURE(texture));
    g_object_unref(texture);
    g_clear_object(&opening);
  }

  GstFlowReturn frame(GstSample* sample) {
    if (!sample) return GST_FLOW_EOS;
    g_mutex_lock(&texture->lock);
    g_clear_pointer(&texture->latest, gst_sample_unref);
    texture->latest = sample;
    g_mutex_unlock(&texture->lock);
    fl_texture_registrar_mark_texture_frame_available(owner->registrar, FL_TEXTURE(texture));
    return GST_FLOW_OK;
  }

  gint64 duration() {
    gint64 ns = 0;
    gst_element_query_duration(pipeline, GST_FORMAT_TIME, &ns);
    return MAX(ns, 0) / GST_MSECOND;
  }

  gint64 position() {
    if (ended) return duration();
    gint64 ns = 0;
    gst_element_query_position(pipeline, GST_FORMAT_TIME, &ns);
    return MAX(ns, 0) / GST_MSECOND;
  }

  void failed() {
    error = true;
    if (opening) {
      fail(opening);
      owner->items.erase(id);
    }
  }

  void ready() {
    gint w = 0, h = 0;
    g_mutex_lock(&texture->lock);
    if (texture->latest) {
      auto* caps = gst_caps_get_structure(gst_sample_get_caps(texture->latest), 0);
      gst_structure_get_int(caps, "width", &w);
      gst_structure_get_int(caps, "height", &h);
    }
    g_mutex_unlock(&texture->lock);
    if (!audio && !w) return failed();
    g_autoptr(FlValue) result = fl_value_new_map();
    number(result, "texture", id);
    number(result, "width", w);
    number(result, "height", h);
    number(result, "durationMs", duration());
    fl_method_call_respond_success(opening, result, nullptr);
    g_clear_object(&opening);
  }

  void start(const char* path) {
    if (!pipeline) return failed();
    g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
    if (!uri) return failed();
    auto* sink = gst_element_factory_make("appsink", nullptr);
    if (!sink) return failed();
    g_autoptr(GstCaps) caps = gst_caps_from_string("video/x-raw,format=RGBA,pixel-aspect-ratio=1/1");
    gst_app_sink_set_caps(GST_APP_SINK(sink), caps);
    GstAppSinkCallbacks cb = {};
    cb.new_sample = [](GstAppSink* s, gpointer p) {
      return static_cast<Player*>(p)->frame(gst_app_sink_pull_sample(s));
    };
    cb.new_preroll = [](GstAppSink* s, gpointer p) {
      return static_cast<Player*>(p)->frame(gst_app_sink_pull_preroll(s));
    };
    gst_app_sink_set_callbacks(GST_APP_SINK(sink), &cb, this, nullptr);
    g_object_set(pipeline, "uri", uri, "video-sink", sink, nullptr);
    g_autoptr(GstBus) bus = gst_element_get_bus(pipeline);
    watch = gst_bus_add_watch(bus, [](GstBus*, GstMessage* message, gpointer data) -> gboolean {
      auto* p = static_cast<Player*>(data);
      switch (GST_MESSAGE_TYPE(message)) {
        case GST_MESSAGE_ASYNC_DONE:
          if (p->opening) p->ready();
          break;
        case GST_MESSAGE_EOS:
          p->ended = true;
          gst_element_set_state(p->pipeline, GST_STATE_PAUSED);
          break;
        case GST_MESSAGE_ERROR:
          p->failed();
          break;
        default: break;
      }
      return G_SOURCE_CONTINUE;
    }, this);
    if (gst_element_set_state(pipeline, GST_STATE_PAUSED) == GST_STATE_CHANGE_FAILURE) failed();
  }
};

static void handle(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* group = static_cast<Players*>(data);
  auto* args = fl_method_call_get_args(call);
  auto* name = fl_method_call_get_name(call);
  if (g_str_equal(name, "open")) {
    if (!gst_init_check(nullptr, nullptr, nullptr)) return fail(call);
    auto* audio = fl_value_lookup_string(args, "audio");
    auto player = std::make_unique<Player>(group, call, audio && fl_value_get_bool(audio));
    auto* p = player.get();
    group->items.emplace(p->id, std::move(player));
    p->start(fl_value_get_string(fl_value_lookup_string(args, "path")));
    return;
  }
  auto* key = fl_value_lookup_string(args, "texture");
  if (!key) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  auto it = group->items.find(fl_value_get_int(key));
  if (it == group->items.end()) return fail(call, "closed");
  auto* p = it->second.get();
  g_autoptr(FlValue) result = nullptr;
  if (g_str_equal(name, "close")) {
    group->items.erase(it);
  } else if (p->error) {
    return fail(call, "playback");
  } else if (g_str_equal(name, "state")) {
    result = fl_value_new_map();
    number(result, "positionMs", p->position());
    number(result, "durationMs", p->duration());
    GstState state;
    gst_element_get_state(p->pipeline, &state, nullptr, 0);
    fl_value_set_string_take(result, "playing", fl_value_new_bool(!p->ended && state == GST_STATE_PLAYING));
  } else if (g_str_equal(name, "speed") || g_str_equal(name, "seek")) {
    auto* speed = fl_value_lookup_string(args, "speed");
    double rate = speed ? fl_value_get_float(speed) : p->rate;
    gint64 pos = speed ? p->position() : fl_value_get_int(fl_value_lookup_string(args, "positionMs"));
    bool ok = gst_element_seek(p->pipeline, rate, GST_FORMAT_TIME,
        static_cast<GstSeekFlags>(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_ACCURATE),
        GST_SEEK_TYPE_SET, pos * GST_MSECOND, GST_SEEK_TYPE_NONE, GST_CLOCK_TIME_NONE);
    if (ok) {
      p->rate = rate;
      p->ended = false;
    }
    if (speed) result = fl_value_new_bool(ok);
  } else if (g_str_equal(name, "pause") || g_str_equal(name, "play")) {
    gst_element_set_state(p->pipeline, g_str_equal(name, "play") ? GST_STATE_PLAYING : GST_STATE_PAUSED);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

extern "C" G_MODULE_EXPORT void pua_register_video(FlEngine* engine) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(fl_engine_get_binary_messenger(engine),
      "dsh/media_video", FL_METHOD_CODEC(codec));
  auto* players = new Players{fl_engine_get_texture_registrar(engine), {}};
  fl_method_channel_set_method_call_handler(channel, handle, players,
      [](gpointer p) { delete static_cast<Players*>(p); });
}
