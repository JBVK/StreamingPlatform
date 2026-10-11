// ListObjectsV2 is an operation on the bucket root, but the root of this
// distribution serves the player page, so /videos is rewritten to / here.
function handler(event) {
  if (event.request.uri === '/videos') {
    event.request.uri = '/';
  }
  return event.request;
}
