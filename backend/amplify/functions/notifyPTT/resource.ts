import { defineFunction, secret } from '@aws-amplify/backend';

export const notifyPTT = defineFunction({
  name: 'notifyPTT',
  entry: './handler.ts',
  timeoutSeconds: 10,
  // We map secrets to environment variables so the handler can access them securely
  environment: {
    BUNDLE_ID: secret('APNS_BUNDLE_ID'),
    TEAM_ID: secret('APNS_TEAM_ID'),
    KEY_ID: secret('APNS_KEY_ID'),
    APNS_KEY_CONTENT: secret('APNS_P8_KEY')
  }
});
