import { defineStorage } from '@aws-amplify/backend';

export const storage = defineStorage({
  name: 'skiPTTStorage',
  access: (allow) => ({
    'audio/*': [
      // Allow any signed-in user to upload and listen
      allow.authenticated.to(['read', 'write'])
    ]
  })
});