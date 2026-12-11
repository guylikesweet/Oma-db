/* Firebase Cloud Messaging service worker. Public web config is supplied by the
 * registration URL; no service-account credentials or server secrets belong here. */
importScripts("https://www.gstatic.com/firebasejs/11.6.1/firebase-app-compat.js");
importScripts("https://www.gstatic.com/firebasejs/11.6.1/firebase-messaging-compat.js");

const params = new URLSearchParams(self.location.search);
const config = {
  apiKey: params.get("apiKey") || "",
  authDomain: params.get("authDomain") || "",
  projectId: params.get("projectId") || "",
  storageBucket: params.get("storageBucket") || "",
  messagingSenderId: params.get("messagingSenderId") || "",
  appId: params.get("appId") || ""
};

if (config.apiKey && config.projectId && config.messagingSenderId && config.appId) {
  firebase.initializeApp(config);
  const messaging = firebase.messaging();
  messaging.onBackgroundMessage(function(payload) {
    const data = payload.data || {};
    self.registration.showNotification(data.title || (payload.notification && payload.notification.title) || "OmaSales", {
      body: data.body || (payload.notification && payload.notification.body) || "",
      icon: "/webapp/icons/Icon-192.png",
      badge: "/webapp/icons/Icon-192.png",
      tag: data.notification_id || data.chat_message_id || undefined,
      data: data
    });
  });
}

self.addEventListener("notificationclick", function(event) {
  event.notification.close();
  const data = event.notification.data || {};
  const messageId = data.chat_message_id || "";
  const url = "/webapp/" + (messageId ? "?chat_message_id=" + encodeURIComponent(messageId) : "");
  event.waitUntil(clients.matchAll({ type: "window", includeUncontrolled: true }).then(function(clientList) {
    for (const client of clientList) {
      if ("focus" in client) {
        return client.focus().then(function() {
          if (messageId && "navigate" in client) return client.navigate(url);
        });
      }
    }
    return clients.openWindow(url);
  }));
});
