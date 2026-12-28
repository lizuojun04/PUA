// An example relay wraps both JSON and individual SSE payloads in a data field.
export const provider = {
  inferenceUrl: base => base + '/predict',
  modelsUrl: base => base + '/available',
  headers({ authorization, ...headers }, token) { return { ...headers, 'x-relay-key': token }; },
  modelIds: body => body.available,
  encodeRequest(ir, options, base) { return { data: base.encodeRequest(ir, options) }; },
  decodeResponse(body, options, base) { return base.decodeResponse(body.data, options); },
  createUpstreamStreamDecoder(options, base) {
    const decoder = base.createUpstreamStreamDecoder(options);
    return {
      push(frame) {
        if (frame.data === '[DONE]') return decoder.push(frame);
        return decoder.push({ ...frame, data: JSON.stringify(JSON.parse(frame.data).data) });
      },
      finish: () => decoder.finish(),
    };
  },
};
