import { mountColmapViewer } from './component.js';

const status = document.querySelector('#status');
const host = document.querySelector('#viewer');

async function localFile(name, url, signal) {
  const response = await fetch(url, {signal});
  if (!response.ok) throw new Error(`Could not read ${name}`);
  const content = await response.blob();
  return {
    path: name,
    file: new File([content], name.split('/').at(-1), {type: content.type}),
  };
}

function selectedImages(selection) {
  if (selection?.type === 'image') return [selection.value.id];
  if (selection?.type === 'point') return new Set(selection.value.track.map(observation => observation.imageId));
  return [];
}

async function openProject() {
  const response = await fetch('/colmap/catalog.json');
  if (!response.ok) throw new Error('Could not open the COLMAP model');
  const {model, photos} = await response.json();
  const handle = mountColmapViewer(host, {title: 'COLMAP tracks'});
  const entries = await Promise.all(Object.entries(model).map(([name, url]) => localFile(name, url)));
  await handle.load(entries);
  host.querySelector('[data-viewer="connections"]').checked = true;
  handle.viewer.updateSettings({showConnections: true});
  status.hidden = true;

  const loaded = new Set();
  const upstreamSelection = handle.viewer.onSelection;
  let request;
  handle.viewer.onSelection = selection => {
    upstreamSelection?.(selection);
    request?.abort();
    const needed = [...selectedImages(selection)].map(String)
      .filter(id => photos[id] && !loaded.has(id));
    if (!needed.length) return;
    request = new AbortController();
    const {signal} = request;
    void (async () => {
      const images = [];
      for (let start = 0; start < needed.length && !signal.aborted; start += 6) {
        const batch = await Promise.allSettled(needed.slice(start, start + 6).map(async id => {
          const {name, url} = photos[id];
          return {id, entry: await localFile(name, url, signal)};
        }));
        for (const result of batch) {
          if (result.status === 'fulfilled') images.push(result.value);
        }
      }
      if (signal.aborted || !images.length) return;
      await handle.load(images.map(image => image.entry));
      for (const {id} of images) loaded.add(id);
    })().catch(error => {
      if (!signal.aborted) console.error('Could not display COLMAP photos', error);
    });
  };
  window.addEventListener('pagehide', () => {
    request?.abort();
    handle.dispose();
  }, {once: true});
}

openProject().catch(error => {
  status.textContent = error.message;
  console.error(error);
});
