#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <algorithm>
#include <cstring>

static void received_png(GtkClipboard*, GtkSelectionData* data, gpointer pending) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(pending);
  const gint size = gtk_selection_data_get_length(data);
  const guint8* content = gtk_selection_data_get_data(data);
  constexpr guint8 png[] = {137, 80, 78, 71, 13, 10, 26, 10};
  if (size < static_cast<gint>(sizeof(png)) || std::memcmp(content, png, sizeof(png)) != 0) {
    fl_method_call_respond_error(call, "image-read", nullptr, nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) bytes = fl_value_new_uint8_list(content, size);
  fl_method_call_respond_success(call, bytes, nullptr);
}

static void received_image(GtkClipboard*, GdkPixbuf* image, gpointer pending) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(pending);
  g_autofree gchar* buffer = nullptr;
  gsize length = 0;
  if (!image || !gdk_pixbuf_save_to_buffer(image, &buffer, &length, "png", nullptr, "compression", "1", nullptr)) {
    fl_method_call_respond_error(call, "image-encode", nullptr, nullptr, nullptr);
    return;
  }
  g_autoptr(FlValue) bytes = fl_value_new_uint8_list(reinterpret_cast<guint8*>(buffer), length);
  fl_method_call_respond_success(call, bytes, nullptr);
}

static void targets(GtkClipboard* clipboard, GdkAtom* types, gint count, gpointer pending) {
  // X11 owners such as xclip may return text even when asked for image/png.
  // Check TARGETS first, so Flutter can handle an ordinary paste untouched.
  if (count <= 0 || !gtk_targets_include_image(types, count, FALSE)) {
    g_autoptr(FlMethodCall) call = FL_METHOD_CALL(pending);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  // Screenshots are usually already PNG. Avoid recompressing the desktop.
  const GdkAtom png = gdk_atom_intern_static_string("image/png");
  if (std::find(types, types + count, png) != types + count) {
    gtk_clipboard_request_contents(clipboard, png, received_png, pending);
  } else {
    gtk_clipboard_request_image(clipboard, received_image, pending);
  }
}

void register_image_clipboard(FlEngine* engine) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "pua/image_clipboard", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, [](FlMethodChannel*, FlMethodCall* call, gpointer) {
    if (g_strcmp0(fl_method_call_get_name(call), "readPng") != 0) {
      fl_method_call_respond_not_implemented(call, nullptr);
      return;
    }
    gtk_clipboard_request_targets(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD), targets, g_object_ref(call));
  }, nullptr, nullptr);
}
