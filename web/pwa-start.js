async function startBoothScan() {
  if ('serviceWorker' in navigator) {
    try {
      await navigator.serviceWorker.register('service-worker.js');
      let timeout;
      try {
        await Promise.race([
          navigator.serviceWorker.ready,
          new Promise((_, reject) => {
            timeout = setTimeout(() => reject(new Error('Offline setup timed out')), 45000);
          }),
        ]);
      } finally {
        clearTimeout(timeout);
      }
    } catch (error) {
      console.warn('Booth Scan offline setup:', error);
    }
  }
  const script = document.createElement('script');
  script.src = 'flutter_bootstrap.js';
  document.head.append(script);
}

startBoothScan();
