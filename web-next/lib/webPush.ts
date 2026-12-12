import { getApp, getApps, initializeApp } from "firebase/app";
import { deleteToken, getMessaging, getToken, isSupported, onMessage, type Messaging } from "firebase/messaging";
import { apiRequest } from "./api";

const config = {
  apiKey: process.env.NEXT_PUBLIC_FIREBASE_API_KEY || "",
  authDomain: process.env.NEXT_PUBLIC_FIREBASE_AUTH_DOMAIN || "",
  projectId: process.env.NEXT_PUBLIC_FIREBASE_PROJECT_ID || "",
  storageBucket: process.env.NEXT_PUBLIC_FIREBASE_STORAGE_BUCKET || "",
  messagingSenderId: process.env.NEXT_PUBLIC_FIREBASE_MESSAGING_SENDER_ID || "",
  appId: process.env.NEXT_PUBLIC_FIREBASE_APP_ID || "",
};
const vapidKey = process.env.NEXT_PUBLIC_FIREBASE_VAPID_KEY || "";
let foregroundListenerInstalled = false;

export function isBrowserPushConfigured(): boolean {
  return Boolean(config.apiKey && config.projectId && config.messagingSenderId && config.appId && vapidKey);
}

function messagingClient(): Messaging {
  const app = getApps().length ? getApp() : initializeApp(config);
  return getMessaging(app);
}

async function serviceWorkerRegistration(): Promise<ServiceWorkerRegistration> {
  if (!("serviceWorker" in navigator)) throw new Error("This browser does not support service workers.");
  const script = new URL("firebase-messaging-sw.js", document.baseURI);
  for (const [key, value] of Object.entries(config)) script.searchParams.set(key, value);
  const scope = new URL("./", document.baseURI).pathname;
  return navigator.serviceWorker.register(script.toString(), { scope, updateViaCache: "none" });
}

export async function registerBrowserPush(): Promise<void> {
  if (!isBrowserPushConfigured()) throw new Error("Firebase Web configuration is missing from this deployment.");
  if (!window.isSecureContext) throw new Error("Browser notifications require HTTPS.");
  if (!("Notification" in window)) throw new Error("This browser does not support notifications.");
  if (!(await isSupported())) throw new Error("Firebase messaging is not supported in this browser.");
  const permission = await Notification.requestPermission();
  if (permission !== "granted") throw new Error("Notification permission was not granted.");
  const registration = await serviceWorkerRegistration();
  const messaging = messagingClient();
  const token = await getToken(messaging, { vapidKey, serviceWorkerRegistration: registration });
  if (!token) throw new Error("Firebase did not return a browser registration token.");
  await apiRequest("/notifications/register-device", {
    method: "POST",
    body: JSON.stringify({ token, platform: "web" }),
  });
  installForegroundListener(messaging);
}

function installForegroundListener(messaging: Messaging): void {
  if (foregroundListenerInstalled) return;
  onMessage(messaging, payload => {
    const data = payload.data || {};
    if (Notification.permission === "granted" && "serviceWorker" in navigator) {
      void navigator.serviceWorker.ready.then(registration => registration.showNotification(
        data.title || payload.notification?.title || "OmaSales",
        {
          body: data.body || payload.notification?.body || "",
          icon: "/static/logo.png",
          tag: data.notification_id || data.chat_message_id || undefined,
          data,
        },
      ));
    }
  });
  foregroundListenerInstalled = true;
}

export async function refreshBrowserPush(): Promise<void> {
  if (!isBrowserPushConfigured() || !("Notification" in window) || Notification.permission !== "granted") return;
  if (!(await isSupported())) return;
  const scope = new URL("./", document.baseURI).pathname;
  const registration = await navigator.serviceWorker.getRegistration(scope);
  if (!registration) return;
  const messaging = messagingClient();
  const token = await getToken(messaging, { vapidKey, serviceWorkerRegistration: registration });
  if (!token) return;
  await apiRequest("/notifications/register-device", {
    method: "POST",
    body: JSON.stringify({ token, platform: "web" }),
  });
  installForegroundListener(messaging);
}

export async function unregisterBrowserPush(): Promise<void> {
  if (!isBrowserPushConfigured() || !("serviceWorker" in navigator) || !("Notification" in window) || Notification.permission !== "granted") return;
  const registration = await navigator.serviceWorker.getRegistration(new URL("./", document.baseURI).pathname);
  if (!registration) return;
  const messaging = messagingClient();
  const token = await getToken(messaging, { vapidKey, serviceWorkerRegistration: registration });
  if (token) {
    await apiRequest("/notifications/unregister-device", {
      method: "POST",
      body: JSON.stringify({ token }),
    });
    await deleteToken(messaging);
  }
}
