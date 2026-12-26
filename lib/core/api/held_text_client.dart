import 'dart:async';

import 'package:holo/core/api/text_model_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/services/cloud_work.dart';

/// [client], with every request held in the background ([CloudWork]) from
/// before it is sent until it ends, fails or is cancelled. The phone's own
/// model comes back as it is: its jobs hold the service themselves.
TextModelClient heldInBackground(TextModelClient client) =>
    CloudWork.isHeld && client.provider.needsKey ? HeldTextClient(client) : client;

class HeldTextClient implements TextModelClient {
  const HeldTextClient(this._client);

  final TextModelClient _client;

  @override
  ApiProvider get provider => _client.provider;

  @override
  TextCapabilities get capabilities => _client.capabilities;

  @override
  Future<TextReply> complete(TextRequest r) async {
    final hold = await CloudWork.request();
    try {
      return await _client.complete(r);
    } finally {
      hold.end();
    }
  }

  // A controller, not an `async*`: cancelling one of those waits for the
  // provider's next event, minutes away while a model thinks, and a Stop
  // must let go of the service at once.
  @override
  Stream<String> stream(
    TextRequest r, {
    void Function(TextReply usage)? onUsage,
    void Function(String delta)? onThinking,
  }) {
    CloudWork? hold;
    StreamSubscription<String>? answer;
    var isOver = false;
    void release() {
      isOver = true;
      hold?.end();
      hold = null;
    }

    late final StreamController<String> out;
    out = StreamController<String>(
      onListen: () async {
        hold = await CloudWork.request();
        // Cancelled while the service started: never sent.
        if (isOver) return release();
        void close() {
          release();
          unawaited(out.close());
        }

        try {
          answer = _client.stream(r, onUsage: onUsage, onThinking: onThinking).listen(out.add, onError: out.addError, onDone: close);
        } catch (e, st) {
          // A client that refuses the request from the call itself.
          out.addError(e, st);
          close();
        }
        if (out.isPaused) answer?.pause();
      },
      onPause: () => answer?.pause(),
      onResume: () => answer?.resume(),
      onCancel: () {
        release();
        return answer?.cancel();
      },
    );
    return out.stream;
  }
}
