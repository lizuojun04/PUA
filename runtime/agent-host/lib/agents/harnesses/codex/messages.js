function visibleInput(part) {
  switch (part.type) {
    case 'text': return part.text;
    case 'skill': return '$' + part.name;
    case 'mention': return '@' + (part.path ?? part.name);
    case 'localAudio': case 'local_audio': return '[Audio: ' + part.path + ']';
    case 'audio': return '[Audio]';
    default: return '';
  }
}

export function promptText(parts) {
  return parts.map(visibleInput).join('');
}

export function functionOutput({ data, ...event }) {
  const name = [data.namespace, data.name].filter(Boolean).join('.');
  const text = typeof data.output === 'string' ? data.output : data.output.map(part => {
    switch (part.type) {
      case 'input_text': return part.text;
      case 'input_image': return '[Image]';
      case 'input_audio': return '[Audio]';
      case 'encrypted_content': return '[Encrypted content]';
      default: return '[' + part.type + ']';
    }
  }).join('\n');
  const media = (Array.isArray(data.output) ? data.output : []).filter(p => p.image_url || p.audio_url || p.file_id)
    .map(p => ({ type:p.type, url:p.image_url ?? p.audio_url, fileId:p.file_id }));
  return { ...event, ...(media.length && { media }), type: 'native.message', nativeKind: 'tool.output', label: name, text };
}
