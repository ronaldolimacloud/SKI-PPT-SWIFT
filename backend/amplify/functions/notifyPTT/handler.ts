// amplify/functions/notifyPTT/handler.ts
// Ultra-fast live Push-to-Talk notification (no S3 audio, silent wake-up)

import { env } from '$amplify/env/notifyPTT';
import jwt from 'jsonwebtoken';
import {
  DynamoDBClient,
  QueryCommand,
} from '@aws-sdk/client-dynamodb';

const dynamo = new DynamoDBClient({});

// Safe access to the injected table name (Amplify Gen 2)
const PTTUSER_TABLE = process.env.PTTUSER_TABLE!;
if (!PTTUSER_TABLE) {
  throw new Error('PTTUSER_TABLE environment variable is missing');
}

// JWT caching — stays warm in Lambda container for ~50 minutes
let cachedJwt: string | null = null;
let jwtExpiresAt = 0;

const generateAppleJWT = (): string => {
  const now = Date.now();

  if (cachedJwt && now < jwtExpiresAt) {
    return cachedJwt;
  }

  const { TEAM_ID, KEY_ID, APNS_KEY_CONTENT } = env;
  const privateKey = APNS_KEY_CONTENT.replace(/\\n/g, '\n');

  const token = jwt.sign(
    { iss: TEAM_ID, iat: Math.floor(now / 1000) },
    privateKey,
    {
      algorithm: 'ES256',
      header: { alg: 'ES256', kid: KEY_ID },
    }
  );

  cachedJwt = token;
  jwtExpiresAt = now + 50 * 60 * 1000; // 50 minutes
  return token;
};

const sendLivePTTPush = async (deviceToken: string, speakerName: string) => {
  const { BUNDLE_ID } = env;
  const jwtToken = generateAppleJWT();

  const isDev = BUNDLE_ID.includes('dev') || BUNDLE_ID.includes('sandbox');
  const host = isDev ? 'api.sandbox.push.apple.com' : 'api.push.apple.com';

  const payload = {
    aps: {
      'content-available': 1, // Silent + instant wake-up (this is the magic)
    },
    activeSpeaker: speakerName,
    channelUUID: 'E621E1F8-C36C-495A-93FC-0C247A3E6E5F',  // ← ADD THIS
  };

  try {
    const res = await fetch(`https://${host}/3/device/${deviceToken}`, {
      method: 'POST',
      headers: {
        authorization: `bearer ${jwtToken}`,
        'apns-topic': `${BUNDLE_ID}.voip-ptt`,
        'apns-priority': '10',           // ← ADD
        'apns-push-type': 'pushtotalk',        // ← ADD
        'apns-expiration': '0',          // ← ADD
        // NO apns-push-type, NO apns-priority → fastest possible delivery
      },
      body: JSON.stringify(payload),
    });

    if (!res.ok) {
      const text = await res.text();
      console.error(`APNs error ${res.status}: ${text}`);
    }
  } catch (error) {
    console.error('Failed to send push:', error);
  }
};

export const handler = async (event: any) => {
  console.log('notifyPTT triggered');

  for (const record of event.Records || []) {
    if (record.eventName !== 'INSERT') continue;

    const msg = record.dynamodb?.NewImage;
    if (!msg) continue;

    const senderId = msg.senderId?.S;
    if (!senderId) continue;

    // Make it look nice in the app (you can replace with real names later)
    const speakerName = senderId.split('-').pop() || 'Skier';

    try {
      const result = await dynamo.send(
        new QueryCommand({
          TableName: PTTUSER_TABLE,
          Limit: 200, // Safe for Hakuba-scale groups
        })
      );

      const items = result.Items || [];

      // Send live push to everyone except the sender
      for (const user of items) {
        const token = user.pushToken?.S;
        const userDeviceId = user.deviceId?.S;

        if (!token || userDeviceId === senderId) continue;

        await sendLivePTTPush(token, speakerName);
      }
    } catch (error) {
      console.error('DynamoDB query or push failed:', error);
    }
  }

  return { status: 'ok' };
};