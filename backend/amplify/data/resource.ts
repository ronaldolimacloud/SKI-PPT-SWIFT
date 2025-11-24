import { type ClientSchema, a, defineData } from '@aws-amplify/backend';

const schema = a.schema({
  PTTMessage: a.model({
    senderId: a.string().required(),
    audioKey: a.string().required(),
    channelId: a.string().required(),
    duration: a.float(),
  })
  .authorization(allow => [allow.authenticated()]),
  
  PTTUser: a.model({
    deviceId: a.string().required(),
    pushToken: a.string().required(),
  })
  .authorization(allow => [allow.authenticated()])
});

export type Schema = ClientSchema<typeof schema>;

export const data = defineData({
  schema,
  authorizationModes: {
    // 2. MODE: Switch from 'iam' to 'userPool' (Cognito)
    defaultAuthorizationMode: 'userPool',
  },
});
