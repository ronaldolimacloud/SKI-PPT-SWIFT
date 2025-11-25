# Apple PushToTalk (PTT) Framework Rules

These rules ensure compliance with Apple's PushToTalk framework requirements and our specific AWS Amplify implementation.

## 1. Core PTT Lifecycle
- **Joining**: When joining a channel, ALWAYS request microphone permission first.
- **Restoration**: ALWAYS implement `PTChannelRestorationDelegate`. For now, return a static descriptor for the single "Ski Crew" channel.
- **Icons**: Use the custom asset `UIImage(named: "icon")` for the channel descriptor, NOT a system image.

## 2. Token Handling (CRITICAL)
- **Ephemeral Tokens**: The `receivedEphemeralPushToken` delegate method IS THE SOURCE OF TRUTH for the device's address.
- **Action**: When this method is called, you MUST upload the token to the backend immediately.
- **Persistence**: Do NOT cache this token locally. It is "ephemeral" and can change. Always trust the delegate callback.

## 3. Networking & Backend
- **Upload**: Use `SkiNetworkManager.shared.uploadPushToken` to send the token to AppSync.
- **Notification Trigger**: The backend (`notifyPTT` Lambda) MUST use the `.p8` key (stored in Secrets) to sign requests to Apple's APNs server.
- **APNs Headers**:
    - `apns-push-type`: MUST be `pushtotalk`
    - `apns-topic`: MUST typically appear as `YOUR_BUNDLE_ID.voip` (or check specific entitlement config).
    - `apns-priority`: MUST be `10` (Immediate).

## 4. Audio Session
- **Category**: ALWAYS use `.playAndRecord`.
- **Mode**: ALWAYS use `.voiceChat`.
- **Options**: ALWAYS include `.duckOthers` and `.allowBluetoothHFP` (Hands-Free Profile). Do NOT use the deprecated `.allowBluetooth`.

## 5. User Interface
- **Status**: UI updates (isJoined, isTransmitting) MUST happen on the Main Thread (`DispatchQueue.main.async`).
- **Error Handling**: Specifically check for `PTChannelError.channelLimitReached` when joining to provide better user feedback.

## 6. Do Not Touch
- Do NOT revert the `uploadPushToken` logic in `SkiNetworkManager`.
- Do NOT remove the `PTTUser` model from the Amplify schema.
- Do NOT hardcode APNs secrets (Bundle ID, Team ID, Key ID, Key Content) in the code; always use `secret()`.

