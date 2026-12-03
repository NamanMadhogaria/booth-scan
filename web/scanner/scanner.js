(() => {
  'use strict';

  const assets = new URL('vendor/', document.currentScript.src);
  const cameraRuns = new WeakMap();
  let ocr;

  function stop(video) {
    cameraRuns.delete(video);
    video.srcObject?.getTracks().forEach((track) => track.stop());
    video.srcObject = null;
  }

  async function start(video) {
    stop(video);
    const run = {};
    cameraRuns.set(video, run);
    video.muted = true;
    video.playsInline = true;
    const stream = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: {
        facingMode: { ideal: 'environment' },
        width: { ideal: 1920 },
        height: { ideal: 1080 },
      },
    });
    if (cameraRuns.get(video) !== run) {
      stream.getTracks().forEach((track) => track.stop());
      return false;
    }
    video.srcObject = stream;
    try {
      await video.play();
      return Boolean(stream.getVideoTracks()[0]?.getCapabilities?.().torch);
    } catch (error) {
      if (cameraRuns.get(video) === run) stop(video);
      throw error;
    }
  }

  function torch(video, enabled) {
    return video.srcObject?.getVideoTracks()[0]?.applyConstraints({
      advanced: [{ torch: enabled }],
    }) ?? Promise.resolve();
  }

  function focus(video) {
    const track = video.srcObject?.getVideoTracks()[0];
    if (!track?.getCapabilities?.().focusMode?.includes('continuous')) {
      return Promise.resolve();
    }
    return track.applyConstraints({ advanced: [{ focusMode: 'continuous' }] });
  }

  async function loadPhoto(bytes) {
    const url = URL.createObjectURL(new Blob([bytes]));
    const image = new Image();
    try {
      await new Promise((resolve, reject) => {
        image.onload = resolve;
        image.onerror = reject;
        image.src = url;
      });
      return image;
    } finally {
      URL.revokeObjectURL(url);
    }
  }

  function readCode(context, width, height) {
    const rgba = context.getImageData(0, 0, width, height).data;
    const gray = new Uint8ClampedArray(width * height);
    for (let index = 0; index < gray.length; index++) {
      const pixel = index * 4;
      gray[index] = (rgba[pixel] + 2 * rgba[pixel + 1] + rgba[pixel + 2]) / 4;
    }
    const source = new ZXing.RGBLuminanceSource(gray, width, height);
    const bitmap = new ZXing.BinaryBitmap(new ZXing.HybridBinarizer(source));
    const readers = [
      new ZXing.QRCodeReader(), new ZXing.Code128Reader(), new ZXing.Code39Reader(),
      new ZXing.PDF417Reader(), new ZXing.DataMatrixReader(), new ZXing.AztecCodeReader(),
    ];
    for (const reader of readers) {
      try {
        return reader.decode(bitmap).getText();
      } catch (_) {
        // Most badge photos do not contain a code of this format.
      }
    }
    return null;
  }

  function getOcr() {
    ocr ??= Tesseract.createWorker('eng', 1, {
      workerPath: new URL('worker.min.js', assets).href,
      corePath: new URL('core/', assets).href,
      langPath: new URL('lang/', assets).href,
      workerBlobURL: false,
    }).catch((error) => {
      ocr = undefined;
      throw error;
    });
    return ocr;
  }

  let previousRead = Promise.resolve();
  async function read(source, left, top, width, height, maxSize) {
    const image = source instanceof HTMLVideoElement ? source : await loadPhoto(source);
    const sourceWidth = width || image.naturalWidth;
    const sourceHeight = height || image.naturalHeight;
    const scale = Math.min(1, maxSize / Math.max(sourceWidth, sourceHeight));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(sourceWidth * scale));
    canvas.height = Math.max(1, Math.round(sourceHeight * scale));
    const context = canvas.getContext('2d', { willReadFrequently: true });
    context.drawImage(image, left, top, sourceWidth, sourceHeight, 0, 0, canvas.width, canvas.height);

    // Share one OCR worker across captures so repeated scans stay responsive.
    const result = previousRead.then(async () => {
      const code = readCode(context, canvas.width, canvas.height);
      try {
        const worker = await getOcr();
        const { data } = await worker.recognize(canvas, {}, { blocks: true });
        const lines = (data.blocks ?? []).flatMap((block) =>
          block.paragraphs.flatMap((paragraph) => paragraph.lines.map((line) => ({
            text: line.text.trim(),
            left: line.bbox.x0, top: line.bbox.y0,
            right: line.bbox.x1, bottom: line.bbox.y1,
          }))),
        );
        return { code, text: data.text.trim(), lines, textError: false };
      } catch (_) {
        return { code, text: '', lines: [], textError: true };
      }
    });
    previousRead = result.catch(() => {});
    return result;
  }

  window.boothScanner = { start, stop, torch, focus, read };
})();
