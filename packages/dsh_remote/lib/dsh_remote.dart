/// Pure-Dart client for ds-harness-remote (https://github.com/liguobao/ds-harness-remote,
library;

export 'package:dsh_client/dsh_client.dart';

export 'src/account/remote_account.dart'
    show
        HostTrustPrompt,
        RemoteAccount,
        RemoteHost,
        RemoteHostTrust,
        RemoteLogin,
        RemotePairedHost,
        RemotePairing,
        RemoteUser;
export 'src/account/secret_store.dart';
export 'src/carrier/tunnel_carrier.dart';
export 'src/channel/rpc_client.dart';
export 'src/dsh_web.dart';
export 'src/session_transfer.dart';
export 'src/channel/secure_channel.dart';
export 'src/crypto/noise_ik.dart'
    show
        NoiseIkSession,
        NoiseRole,
        NoiseSessionError,
        X25519KeyPair,
        createNoisePrologue,
        formatFingerprint,
        identityFingerprint,
        noiseIkProtocol,
        x25519;
export 'src/pairing/device_pairing.dart';
export 'src/protocol/control.dart' show ControlFrame, ControlFrameLimits, ProtocolError, protocolVersion;
export 'src/protocol/messages.dart' show RemoteMessage, SecureMessageCodec, maxSecureMessageBytes;
export 'src/server/server_api.dart';
export 'src/state.dart';
export 'src/transport/peer_connection.dart';
export 'src/transport/relay_transport.dart';
export 'src/transport/transport.dart';
export 'src/transport/webrtc_transport.dart';

export 'src/gateway/channel.dart';
export 'src/gateway/dial.dart';
export 'src/gateway/pair_link.dart';
export 'src/gateway/session.dart';
