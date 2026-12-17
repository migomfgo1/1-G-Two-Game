(() => {
  'use strict';

  // The diary only stores IDs. Keep the two image sizes in the same transaction.
  let connection;
  function database() {
    if (!connection) {
      connection = new Promise((resolve, reject) => {
        const request = indexedDB.open('apex.diary.photos', 1);
        request.onupgradeneeded = () => request.result.createObjectStore('images');
        request.onerror = () => reject(request.error);
        request.onsuccess = () => {
          const db = request.result;
          db.onclose = () => { connection = null; };
          db.onversionchange = () => { db.close(); connection = null; };
          resolve(db);
        };
      }).catch(error => { connection = null; throw error; });
    }
    return connection;
  }

  async function transaction(mode, run) {
    const db = await database();
    return new Promise((resolve, reject) => {
      const tx = db.transaction('images', mode);
      tx.onabort = () => reject(tx.error || new Error('Photo transaction aborted'));
      let result;
      tx.oncomplete = () => resolve(result?.result);
      try {
        result = run(tx.objectStore('images'));
      } catch (error) {
        tx.abort();
        reject(error);
      }
    });
  }

  function storeImages(drafts) {
    return transaction('readwrite', store => {
      for (const [id, photo] of drafts) {
        store.add(photo.image, id);
        store.add(photo.thumb, id + '.thumb');
      }
    });
  }

  function removeImages(ids) {
    return transaction('readwrite', store => {
      for (const id of ids) {
        store.delete(id);
        store.delete(id + '.thumb');
      }
    });
  }

  async function read(id, drafts, thumbnail = false) {
    const draft = drafts?.get(id);
    if (draft) return thumbnail ? draft.thumb : draft.image;
    const blob = await transaction('readonly', store => store.get(id + (thumbnail ? '.thumb' : '')));
    if (!(blob instanceof Blob)) throw new Error('Missing photo');
    return blob;
  }

  // Re-encoding strips EXIF location data. Release the canvas between shots on iOS.
  async function resize(image, maxSide, quality) {
    const scale = Math.min(1, maxSide / Math.max(image.naturalWidth, image.naturalHeight));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
    canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
    try {
      const ctx = canvas.getContext('2d', { alpha: false });
      ctx.fillStyle = '#fff';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
      return await new Promise((resolve, reject) => {
        canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error('Image conversion failed')), 'image/jpeg', quality);
      });
    } finally {
      canvas.width = canvas.height = 0;
    }
  }

  async function prepare(file) {
    if (!file.size || !/^image\//.test(file.type) || file.type === 'image/svg+xml') throw new Error('Invalid image');
    const original = URL.createObjectURL(file);
    const image = new Image();
    try {
      image.src = original;
      await image.decode();
      return { image: await resize(image, 2048, .89), thumb: await resize(image, 240, .79) };
    } finally {
      image.removeAttribute('src');
      URL.revokeObjectURL(original);
    }
  }

  function makeButton(className, label, content) {
    const button = document.createElement('button');
    button.type = 'button';
    button.className = className;
    button.setAttribute('aria-label', label);
    button.innerHTML = content;
    return button;
  }

  const viewer = document.getElementById('photo-viewer');
  const counter = viewer.querySelector('.photo-counter');
  const current = viewer.querySelector('img');
  const status = viewer.querySelector('[role=status]');
  const back = viewer.querySelector('.photo-prev');
  const next = viewer.querySelector('.photo-next');
  let active;
  let version = 0;
  let url;

  function clearImage() {
    version++;
    current.removeAttribute('src');
    if (url) URL.revokeObjectURL(url);
    url = null;
  }

  async function display(step) {
    clearImage();
    const ticket = version;
    const { ids, drafts } = active;
    const i = active.index = (active.index + step + ids.length) % ids.length;
    counter.textContent = `${i + 1} / ${ids.length}`;
    back.hidden = next.hidden = ids.length < 2;
    current.alt = `Photo ${i + 1} of ${ids.length}`;
    status.textContent = 'Loading photo…';
    try {
      const blob = await read(ids[i], drafts);
      if (ticket !== version) return;
      url = URL.createObjectURL(blob);
      current.src = url;
      await current.decode();
      if (ticket === version) status.textContent = '';
    } catch {
      if (ticket === version) status.textContent = 'This photo is unavailable.';
    }
  }

  function openViewer(button, ids, index, drafts) {
    const parent = button.closest('#overlay') || document.getElementById('app');
    active = { button, parent, ids, index, drafts };
    parent.setAttribute('inert', '');
    viewer.hidden = false;
    viewer.querySelector('.photo-close').focus({ preventScroll: true });
    display(0);
  }

  function closeViewer() {
    clearImage();
    viewer.hidden = true;
    active.parent.removeAttribute('inert');
    active.button.focus({ preventScroll: true });
    active = null;
  }

  viewer.querySelector('.photo-close').onclick = closeViewer;
  back.onclick = () => display(-1);
  next.onclick = () => display(1);
  document.addEventListener('keydown', event => {
    if (!active) return;
    if (event.key === 'Escape') closeViewer();
    else if (event.key === 'ArrowLeft') display(-1);
    else if (event.key === 'ArrowRight') display(1);
    else return;
    event.preventDefault();
    event.stopImmediatePropagation();
  }, true);
  let start;
  viewer.addEventListener('touchstart', event => {
    start = event.touches.length === 1 ? event.touches[0] : null;
  }, { passive: true });
  viewer.addEventListener('touchend', event => {
    if (!start || !active || active.ids.length < 2 || window.visualViewport?.scale > 1) return;
    const end = event.changedTouches[0];
    const distance = end.clientX - start.clientX;
    if (Math.abs(distance) > 48 && Math.abs(distance) > Math.abs(end.clientY - start.clientY)) display(distance < 0 ? 1 : -1);
    start = null;
  });

  async function showThumbnail(button, id, drafts) {
    let source;
    const image = button.querySelector('img');
    try {
      const blob = await read(id, drafts, true);
      if (!button.isConnected) return;
      source = URL.createObjectURL(blob);
      image.src = source;
      await image.decode();
    } catch {
      image.replaceWith('!');
      button.setAttribute('aria-label', 'Photo unavailable');
    } finally {
      if (source) URL.revokeObjectURL(source);
    }
  }

  function thumbnail(ids, index, drafts) {
    const button = makeButton('photo-thumb', `View photo ${index + 1} of ${ids.length}`, '<img alt="" draggable="false">');
    button.onclick = () => openViewer(button, ids, index, drafts);
    showThumbnail(button, ids[index], drafts);
    return button;
  }

  function populate(root) {
    for (const host of root.querySelectorAll('[data-photos]')) {
      const ids = JSON.parse(host.dataset.photos);
      if (host.closest('.entry')) {
        const cover = thumbnail(ids, 0);
        if (ids.length > 1) cover.insertAdjacentHTML('beforeend', `<span>+${ids.length - 1}</span>`);
        host.append(cover);
      } else {
        ids.forEach((_, i) => host.append(thumbnail(ids, i)));
      }
    }
  }

  function attach(form, saved = []) {
    const ids = [...saved];
    const drafts = new Map();
    const editor = form.querySelector('.photo-editor');
    editor.innerHTML = `<label class="photo-picker">
      <svg aria-hidden="true" viewBox="0 0 24 24"><rect x="2" y="5" width="17" height="16" rx="3"/><circle cx="7.5" cy="10" r="1.5"/><path d="m3 18 5-4 3 2 4-5 4 4M20 1v6m-3-3h6"/></svg>
      Add photos<input type="file" accept="image/*" multiple aria-label="Add photos">
      </label><div class="photo-strip"></div><div class="photo-status" role="status"></div>`;
    const input = editor.querySelector('input');
    const strip = editor.querySelector('.photo-strip');
    const message = editor.querySelector('.photo-status');
    const submit = form.querySelector('[type=submit]');

    function draw() {
      strip.replaceChildren();
      ids.forEach((id, i) => {
        const tile = document.createElement('div');
        const remove = makeButton('photo-remove', `Remove photo ${i + 1}`, '<svg aria-hidden="true" viewBox="0 0 24 24"><path d="m6 6 12 12M6 18 18 6"/></svg>');
        remove.onclick = () => {
          drafts.delete(id);
          ids.splice(i, 1);
          draw();
        };
        tile.append(thumbnail(ids, i, drafts), remove);
        strip.append(tile);
      });
    }

    input.onchange = async () => {
      const files = Array.from(input.files);
      input.value = '';
      if (!files.length) return;
      input.disabled = submit.disabled = true;
      strip.setAttribute('inert', '');
      let failed = false;
      for (const [i, file] of files.entries()) {
        if (!form.isConnected) return;
        message.textContent = `Preparing photo ${i + 1} of ${files.length}…`;
        try {
          const photo = await prepare(file);
          const id = Array.from(crypto.getRandomValues(new Uint32Array(4)), n => n.toString(16).padStart(8, '0')).join('');
          drafts.set(id, photo);
          ids.push(id);
        } catch {
          failed = true;
        }
      }
      if (!form.isConnected) return;
      draw();
      strip.scrollLeft = strip.scrollWidth;
      message.textContent = failed ? 'Some photos could not be opened. Try a JPEG or PNG.' : '';
      strip.removeAttribute('inert');
      input.disabled = submit.disabled = false;
    };
    draw();
    return { ids, drafts };
  }

  window.DiaryPhotos = { attach, populate, storeImages, removeImages };
})();
