import { createApp } from 'vue'
import App from './App.vue'
import './style.css'
import './pwa.css'

if ('serviceWorker' in navigator && (import.meta.env.PROD || window.isSecureContext)) {
  window.addEventListener('load', () => navigator.serviceWorker.register('/sw.js').catch(error => console.error('Service worker kaydedilemedi:', error)))
}

createApp(App).mount('#app')
