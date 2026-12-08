if ('serviceWorker' in navigator) {
  const workerURL = new URL('./sw.js', location.href);
  const release = new URL(import.meta.url).pathname.match(/\/releases\/([a-f0-9]{16})\/offline\.js$/)?.[1];
  navigator.serviceWorker.register(workerURL, { updateViaCache: 'none' })
    .then((registration) => {
      if (!release || !location.pathname.endsWith('/live.html')) return;
      const activate = (worker) => {
        if (!worker) return;
        const requestActivation = () => {
          if (worker.state === 'installed') worker.postMessage(`activate-web-release:${release}`);
        };
        worker.addEventListener('statechange', requestActivation);
        requestActivation();
      };
      registration.addEventListener('updatefound', () => activate(registration.installing));
      activate(registration.waiting || registration.installing);
      return registration.update();
    })
    .catch((error) => console.warn('妆匣离线功能暂未就绪', error));
}
