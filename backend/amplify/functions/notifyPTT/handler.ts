import type { Schema } from '../../data/resource';
import jwt from 'jsonwebtoken';
import { env } from '$amplify/env/notifyPTT';

// 1. Define the specific event type for DynamoDB Streams
type DynamoDBStreamEvent = {
  Records: {
    eventName: 'INSERT' | 'MODIFY' | 'REMOVE';
    dynamodb: {
      NewImage?: any;
    };
  }[];
};

export const handler = async (event: DynamoDBStreamEvent) => {
  console.log('🚀 Triggered by DynamoDB Event');

  // 2. Loop through records (we only care about INSERTs of new messages)
  for (const record of event.Records) {
    if (record.eventName === 'INSERT') {
      const newMessage = record.dynamodb.NewImage;
      if (!newMessage) continue;

      const senderId = newMessage.senderId.S;
      const channelId = newMessage.channelId.S;
      
      console.log(`Processing message from ${senderId} in channel ${channelId}`);

      // 3. In a real app, you would query DynamoDB here to get all 'PTTUser' tokens.
      // For simplicity in this scaffold, we assume you pass tokens or query them.
      // NOTE: To query DynamoDB from this Lambda, you need to grant it access in `backend.ts`.
      
      // MOCK: For now, we just show WHERE the sending logic goes.
      // In production: await sendPushToAllUsers(channelId, senderId);
    }
  }
  
  return { status: 'done' };
};

// Helper to Generate JWT for Apple Auth
const generateAppleJWT = () => {
  const { TEAM_ID, KEY_ID, APNS_KEY_CONTENT } = env;
  
  // Clean up the key content if copied with newlines
  const privateKey = APNS_KEY_CONTENT.replace(/\\n/g, '\n');

  const token = jwt.sign(
    {
      iss: TEAM_ID,
      iat: Math.floor(Date.now() / 1000),
    },
    privateKey,
    {
      header: {
        alg: 'ES256',
        kid: KEY_ID,
      },
    }
  );
  return token;
};

// Helper to send the actual request to Apple
const sendPush = async (deviceToken: string, channelId: string) => {
    const { BUNDLE_ID } = env;
    const jwtToken = generateAppleJWT();
    
    // Use 'api.sandbox.push.apple.com' for Dev, 'api.push.apple.com' for Prod
    const url = `https://api.sandbox.push.apple.com/3/device/${deviceToken}`;
    
    const body = {
        aps: {
            "content-available": 1, // Background Wakeup
            "sound": "chime.aiff",
            "timestamp": Math.floor(Date.now() / 1000),
            "event": "create", // Custom data for your app
            "channelId": channelId
        },
        // The critical part for PTT Framework
        "apns-push-type": "pushtotalk" 
    };

    try {
        const response = await fetch(url, {
            method: 'POST',
            headers: {
                'authorization': `bearer ${jwtToken}`,
                'apns-topic': `${BUNDLE_ID}.voip`, // Note: PTT often uses the VoIP topic or main bundle ID depending on setup. Check Apple docs for PTT specifics.
                'apns-push-type': 'pushtotalk',
                'apns-priority': '10'
            },
            body: JSON.stringify(body)
        });
        
        console.log(`Push Sent: ${response.status}`);
    } catch (error) {
        console.error('Push Failed', error);
    }
};

