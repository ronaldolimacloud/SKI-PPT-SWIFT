// amplify/functions/notifyPTT/resource.ts
import { defineFunction, secret } from '@aws-amplify/backend';

export const notifyPTT = defineFunction({
  name: 'notifyPTT',
  entry: './handler.ts',
  timeoutSeconds: 15,

  // This is the ONLY correct way in Amplify Gen 2
  environment: {
    PTTUSER_TABLE: '${PTTUser}',        // ← automatically becomes real table name
    BUNDLE_ID: secret('APNS_BUNDLE_ID'),
    TEAM_ID: secret('APNS_TEAM_ID'),
    KEY_ID: secret('APNS_KEY_ID'),
    APNS_KEY_CONTENT: secret('APNS_P8_KEY'),
  },
});