if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register(new URL('./sw.js', import.meta.url), { updateViaCache: 'none' }).catch((error) => {
    console.warn('妆匣离线功能暂未就绪', error);
  });
}
