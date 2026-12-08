(() => {
  'use strict';

  const WS_FRAME_SIZE = 512 * 1024; // 512 KB frames over persistent WebSocket (fast + low Safari RAM)
  const WS_MAX_BUFFERED = 2 * 1024 * 1024; // 2 MB backpressure cap in Safari
  const HTTP_CHUNK_SIZE = 1024 * 1024; // 1 MB HTTP fallback chunks
  const SLICE_READ_TIMEOUT_MS = 25000;
  const FETCH_CHUNK_TIMEOUT_MS = 30000;
  const MAX_CHUNK_RETRIES = 3;

  const params = new URLSearchParams(window.location.search);
  const token = (params.get('token') || '').trim();

  const state = {
    files: [],
    serverLimits: {
      maxFileSizeBytes: 5 * 1024 * 1024 * 1024,
      maxFileCount: 50,
      deviceName: 'Android Device',
      chunkSizeBytes: HTTP_CHUNK_SIZE
    },
    transferId: null,
    isCancelled: false,
    isUploading: false,
    activeAbort: null,
    activeWs: null,
    wakeLock: null,
    approvalTimer: null,
    speedSamples: []
  };

  const el = {
    themeToggle: document.getElementById('themeToggle'),
    themeIconSun: document.getElementById('themeIconSun'),
    themeIconMoon: document.getElementById('themeIconMoon'),
    statusDot: document.getElementById('statusDot'),
    statusTitle: document.getElementById('statusTitle'),
    statusSub: document.getElementById('statusSub'),
    statusBadge: document.getElementById('statusBadge'),
    errorBanner: document.getElementById('errorBanner'),
    errorMessage: document.getElementById('errorMessage'),
    dismissErrorBtn: document.getElementById('dismissErrorBtn'),
    pickerSection: document.getElementById('pickerSection'),
    mediaInput: document.getElementById('mediaInput'),
    docsInput: document.getElementById('docsInput'),
    selectionCard: document.getElementById('selectionCard'),
    selectionSummary: document.getElementById('selectionSummary'),
    fileList: document.getElementById('fileList'),
    clearBtn: document.getElementById('clearBtn'),
    sendBtn: document.getElementById('sendBtn'),
    sendBtnLabel: document.getElementById('sendBtnLabel'),
    emptyState: document.getElementById('emptyState'),
    limitsNote: document.getElementById('limitsNote'),
    approvalSection: document.getElementById('approvalSection'),
    approvalDesc: document.getElementById('approvalDesc'),
    approvalMeta: document.getElementById('approvalMeta'),
    cancelApprovalBtn: document.getElementById('cancelApprovalBtn'),
    progressSection: document.getElementById('progressSection'),
    progressTitle: document.getElementById('progressTitle'),
    progressCurrentFile: document.getElementById('progressCurrentFile'),
    progressPct: document.getElementById('progressPct'),
    progressTrack: document.getElementById('progressTrack'),
    progressFill: document.getElementById('progressFill'),
    statBytes: document.getElementById('statBytes'),
    statSpeed: document.getElementById('statSpeed'),
    statEta: document.getElementById('statEta'),
    uploadFileList: document.getElementById('uploadFileList'),
    retryFailedBtn: document.getElementById('retryFailedBtn'),
    cancelUploadBtn: document.getElementById('cancelUploadBtn'),
    completeSection: document.getElementById('completeSection'),
    completeTitle: document.getElementById('completeTitle'),
    completeDesc: document.getElementById('completeDesc'),
    completeMeta: document.getElementById('completeMeta'),
    sendMoreBtn: document.getElementById('sendMoreBtn')
  };

  function formatBytes(bytes) {
    if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    const i = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
    const value = bytes / Math.pow(1024, i);
    return `${value >= 10 || i === 0 ? value.toFixed(0) : value.toFixed(1)} ${units[i]}`;
  }

  function formatSpeed(bytesPerSec) {
    if (!Number.isFinite(bytesPerSec) || bytesPerSec <= 0) return '—';
    return `${formatBytes(bytesPerSec)}/s`;
  }

  function formatEta(seconds) {
    if (!Number.isFinite(seconds) || seconds < 0 || seconds > 86400) return '—';
    if (seconds < 60) return `${Math.ceil(seconds)}s`;
    const mins = Math.floor(seconds / 60);
    const secs = Math.ceil(seconds % 60);
    return `${mins}m ${secs}s`;
  }

  function getFileIcon(mimeType, name) {
    const type = (mimeType || '').toLowerCase();
    const ext = (name || '').split('.').pop().toLowerCase();
    if (type.startsWith('image/') || ['jpg', 'jpeg', 'png', 'heic', 'heif', 'webp', 'gif'].includes(ext)) return '📸';
    if (type.startsWith('video/') || ['mp4', 'mov', 'm4v', 'avi', 'mkv'].includes(ext)) return '🎬';
    if (type.startsWith('audio/') || ['mp3', 'm4a', 'wav', 'aac', 'flac'].includes(ext)) return '🎵';
    if (ext === 'pdf' || type === 'application/pdf') return '📕';
    if (['zip', 'rar', '7z', 'tar', 'gz'].includes(ext)) return '🗜️';
    return '📄';
  }

  function truncateFilename(name, maxLen = 30) {
    if (!name || name.length <= maxLen) return name || 'file';
    const dotIdx = name.lastIndexOf('.');
    const ext = dotIdx > 0 ? name.slice(dotIdx) : '';
    const keep = Math.max(8, maxLen - ext.length - 3);
    return `${name.slice(0, keep)}...${ext}`;
  }

  function makeId() {
    if (window.crypto && typeof window.crypto.randomUUID === 'function') {
      return window.crypto.randomUUID();
    }
    return `f_${Date.now()}_${Math.random().toString(36).slice(2, 10)}`;
  }

  function authHeaders(extra = {}) {
    return Object.assign({
      'Authorization': `Bearer ${token}`,
      'X-Nexdrop-Token': token
    }, extra);
  }

  function showError(msg) {
    el.errorMessage.textContent = msg;
    el.errorBanner.classList.remove('hidden');
  }

  function clearError() {
    el.errorBanner.classList.add('hidden');
  }

  function setView(viewName) {
    el.pickerSection.classList.toggle('hidden', viewName !== 'picker');
    el.approvalSection.classList.toggle('hidden', viewName !== 'approval');
    el.progressSection.classList.toggle('hidden', viewName !== 'progress');
    el.completeSection.classList.toggle('hidden', viewName !== 'complete');
  }

  async function acquireWakeLock() {
    try {
      if ('wakeLock' in navigator && !state.wakeLock) {
        state.wakeLock = await navigator.wakeLock.request('screen');
      }
    } catch (_) {}
  }

  function releaseWakeLock() {
    try {
      if (state.wakeLock) {
        state.wakeLock.release();
        state.wakeLock = null;
      }
    } catch (_) {}
  }

  function recordSpeedBytes(deltaBytes) {
    if (!Number.isFinite(deltaBytes) || deltaBytes <= 0) return;
    const now = Date.now();
    state.speedSamples.push({ t: now, b: deltaBytes });
    const cutoff = now - 3000;
    while (state.speedSamples.length > 0 && state.speedSamples[0].t < cutoff) {
      state.speedSamples.shift();
    }
  }

  // --- Theme ---
  function initTheme() {
    const saved = localStorage.getItem('nexdrop_theme');
    if (saved === 'light' || saved === 'dark') {
      document.documentElement.setAttribute('data-theme', saved);
    }
    syncThemeIcon();
  }

  function syncThemeIcon() {
    const attr = document.documentElement.getAttribute('data-theme');
    const prefersLight = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches;
    const isLight = attr === 'light' || (!attr && prefersLight);
    el.themeIconSun.classList.toggle('hidden', !isLight);
    el.themeIconMoon.classList.toggle('hidden', isLight);
  }

  el.themeToggle.addEventListener('click', () => {
    const attr = document.documentElement.getAttribute('data-theme');
    const prefersLight = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches;
    const currentlyLight = attr === 'light' || (!attr && prefersLight);
    const next = currentlyLight ? 'dark' : 'light';
    document.documentElement.setAttribute('data-theme', next);
    localStorage.setItem('nexdrop_theme', next);
    syncThemeIcon();
  });

  // --- Receiver Status ---
  async function checkReceiverStatus() {
    if (!token) {
      el.statusDot.className = 'status-dot error';
      el.statusTitle.textContent = 'Missing session token';
      el.statusSub.textContent = 'Please scan the QR code again';
      el.statusBadge.textContent = 'INVALID';
      showError('Session token missing. Scan the QR code from NEXDROP again.');
      return false;
    }

    try {
      const resp = await fetch('/api/status', {
        method: 'GET',
        headers: authHeaders(),
        cache: 'no-store'
      });

      if (resp.status === 401 || resp.status === 403) {
        el.statusDot.className = 'status-dot error';
        el.statusTitle.textContent = 'Session expired';
        el.statusSub.textContent = 'Scan the QR code on Android again';
        el.statusBadge.textContent = 'EXPIRED';
        showError('Session expired or invalid. Please scan the QR code again.');
        return false;
      }

      if (!resp.ok) throw new Error(`HTTP ${resp.status}`);

      const data = await resp.json();
      state.serverLimits.maxFileSizeBytes = data.maxFileSizeBytes || state.serverLimits.maxFileSizeBytes;
      state.serverLimits.maxFileCount = data.maxFileCount || state.serverLimits.maxFileCount;
      state.serverLimits.deviceName = data.deviceName || 'Android Device';

      el.statusDot.className = 'status-dot connected';
      el.statusTitle.textContent = `Connected to ${state.serverLimits.deviceName}`;
      el.statusSub.textContent = 'Ready for high-speed WebSocket transfer';
      el.statusBadge.textContent = 'READY';
      el.limitsNote.textContent =
        `Max ${state.serverLimits.maxFileCount} files per batch • Up to ${formatBytes(state.serverLimits.maxFileSizeBytes)} per file`;
      return true;
    } catch (_) {
      el.statusDot.className = 'status-dot error';
      el.statusTitle.textContent = 'Receiver unreachable';
      el.statusSub.textContent = 'Check that both devices share the same Wi-Fi';
      el.statusBadge.textContent = 'OFFLINE';
      return false;
    }
  }

  // --- File Selection ---
  function addFiles(fileListObj) {
    clearError();
    const incoming = Array.from(fileListObj || []);
    if (incoming.length === 0) return;

    for (const file of incoming) {
      if (state.files.length >= state.serverLimits.maxFileCount) {
        showError(`Maximum ${state.serverLimits.maxFileCount} files allowed per transfer.`);
        break;
      }
      if (file.size <= 0) {
        showError(`"${truncateFilename(file.name)}" is empty (0 bytes) or still in iCloud and was skipped.`);
        continue;
      }
      if (file.size > state.serverLimits.maxFileSizeBytes) {
        showError(`"${truncateFilename(file.name)}" exceeds the ${formatBytes(state.serverLimits.maxFileSizeBytes)} file limit.`);
        continue;
      }

      const duplicate = state.files.some(
        f => f.name === file.name && f.size === file.size && f.file.lastModified === file.lastModified
      );
      if (duplicate) continue;

      const mimeType = file.type || guessMimeFromName(file.name);
      const previewUrl = mimeType.startsWith('image/') ? URL.createObjectURL(file) : null;

      state.files.push({
        id: makeId(),
        file,
        name: file.name || `file_${Date.now()}`,
        size: file.size,
        type: mimeType,
        previewUrl,
        status: 'pending',
        uploadedBytes: 0,
        error: null
      });
    }

    renderSelection();
  }

  function guessMimeFromName(name) {
    const ext = (name || '').split('.').pop().toLowerCase();
    const map = {
      jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', heic: 'image/heic',
      heif: 'image/heif', gif: 'image/gif', webp: 'image/webp',
      mp4: 'video/mp4', mov: 'video/quicktime', m4v: 'video/x-m4v',
      pdf: 'application/pdf', txt: 'text/plain', csv: 'text/csv', zip: 'application/zip'
    };
    return map[ext] || 'application/octet-stream';
  }

  function removeFile(id) {
    const idx = state.files.findIndex(f => f.id === id);
    if (idx === -1) return;
    const [removed] = state.files.splice(idx, 1);
    if (removed && removed.previewUrl) URL.revokeObjectURL(removed.previewUrl);
    renderSelection();
  }

  function clearAllFiles() {
    for (const item of state.files) {
      if (item.previewUrl) URL.revokeObjectURL(item.previewUrl);
    }
    state.files = [];
    el.mediaInput.value = '';
    el.docsInput.value = '';
    renderSelection();
  }

  function renderSelection() {
    const hasFiles = state.files.length > 0;
    el.selectionCard.classList.toggle('hidden', !hasFiles);
    el.emptyState.classList.toggle('hidden', hasFiles);
    el.sendBtn.disabled = !hasFiles || !token;

    const totalSize = state.files.reduce((acc, f) => acc + f.size, 0);
    el.selectionSummary.textContent = `${state.files.length} file${state.files.length === 1 ? '' : 's'} • ${formatBytes(totalSize)}`;
    el.sendBtnLabel.textContent = hasFiles
      ? `SEND ${state.files.length} FILE${state.files.length === 1 ? '' : 'S'} (${formatBytes(totalSize)})`
      : 'SEND FILES';

    el.fileList.innerHTML = '';
    for (const item of state.files) {
      const li = document.createElement('li');
      li.className = 'file-item';

      const thumb = document.createElement('div');
      thumb.className = 'file-thumb';
      if (item.previewUrl) {
        const img = document.createElement('img');
        img.src = item.previewUrl;
        img.alt = item.name;
        img.loading = 'lazy';
        thumb.appendChild(img);
      } else {
        thumb.textContent = getFileIcon(item.type, item.name);
      }

      const meta = document.createElement('div');
      meta.className = 'file-meta';

      const nameEl = document.createElement('div');
      nameEl.className = 'file-name';
      nameEl.textContent = item.name;

      const detEl = document.createElement('div');
      detEl.className = 'file-details';
      const shortType = item.type.split('/')[1] ? item.type.split('/')[1].toUpperCase() : 'FILE';
      detEl.textContent = `${formatBytes(item.size)} • ${shortType}`;

      meta.appendChild(nameEl);
      meta.appendChild(detEl);

      const rmBtn = document.createElement('button');
      rmBtn.className = 'remove-btn';
      rmBtn.type = 'button';
      rmBtn.innerHTML = '&times;';
      rmBtn.setAttribute('aria-label', `Remove ${item.name}`);
      rmBtn.addEventListener('click', () => removeFile(item.id));

      li.appendChild(thumb);
      li.appendChild(meta);
      li.appendChild(rmBtn);
      el.fileList.appendChild(li);
    }
  }

  // --- Transfer Request & Approval ---
  async function startTransferFlow() {
    if (state.files.length === 0 || !token) return;
    clearError();
    state.isCancelled = false;

    const totalBytes = state.files.reduce((acc, f) => acc + f.size, 0);
    el.approvalMeta.textContent =
      `${state.files.length} file${state.files.length === 1 ? '' : 's'} • Total ${formatBytes(totalBytes)}`;
    setView('approval');

    try {
      const resp = await fetch('/api/transfer/request', {
        method: 'POST',
        headers: authHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({
          senderName: detectSenderLabel(),
          files: state.files.map(f => ({
            fileId: f.id,
            name: f.name,
            size: f.size,
            mimeType: f.type
          }))
        })
      });

      if (resp.status === 401 || resp.status === 403) {
        setView('picker');
        showError('Session expired. Please scan the QR code again.');
        return;
      }
      if (resp.status === 413) {
        setView('picker');
        showError('Selection exceeds maximum transfer size or file count.');
        return;
      }
      if (!resp.ok) {
        const errData = await resp.json().catch(() => ({}));
        throw new Error(errData.error || `Request failed (${resp.status})`);
      }

      const data = await resp.json();
      state.transferId = data.transferId;

      if (data.status === 'approved') {
        await runUploads();
      } else {
        await waitForApproval(state.transferId);
      }
    } catch (err) {
      if (!state.isCancelled) {
        setView('picker');
        showError(err.message || 'Connection lost. Make sure you are on the same Wi-Fi network.');
      }
    }
  }

  function detectSenderLabel() {
    const ua = navigator.userAgent || '';
    if (/iPhone/i.test(ua)) return 'iPhone (Safari)';
    if (/iPad/i.test(ua)) return 'iPad (Safari)';
    return 'Mobile Browser';
  }

  function waitForApproval(transferId) {
    return new Promise((resolve, reject) => {
      const poll = async () => {
        if (state.isCancelled) {
          resolve();
          return;
        }
        try {
          const resp = await fetch(`/api/transfer/${encodeURIComponent(transferId)}/status`, {
            headers: authHeaders(),
            cache: 'no-store'
          });
          if (resp.status === 401 || resp.status === 403) {
            reject(new Error('Session expired. Please scan the QR code again.'));
            return;
          }
          if (!resp.ok) {
            reject(new Error('Unable to check receiver approval status.'));
            return;
          }
          const data = await resp.json();
          if (data.status === 'approved') {
            await runUploads();
            resolve();
          } else if (data.status === 'declined') {
            setView('picker');
            showError('Transfer was declined on the Android device.');
            resolve();
          } else if (data.status === 'cancelled' || data.status === 'expired') {
            setView('picker');
            showError('Transfer session expired or was cancelled.');
            resolve();
          } else {
            state.approvalTimer = setTimeout(poll, 650);
          }
        } catch (_) {
          reject(new Error('Connection lost while waiting for approval.'));
        }
      };
      poll();
    });
  }

  // --- Primary WebSocket Binary Stream + HTTP Fetch Fallback ---
  async function runUploads(retryOnlyFailed = false) {
    state.isUploading = true;
    state.isCancelled = false;
    state.speedSamples = [];
    el.retryFailedBtn.classList.add('hidden');
    el.progressTitle.textContent = 'Sending Files…';
    setView('progress');
    await acquireWakeLock();

    for (const item of state.files) {
      if (!retryOnlyFailed || item.status === 'failed') {
        if (item.status !== 'completed') {
          item.status = 'pending';
          item.error = null;
        }
      }
    }
    renderUploadList();
    updateProgressUI();

    for (const item of state.files) {
      if (state.isCancelled) break;
      if (item.status === 'completed') continue;

      item.status = 'uploading';
      renderUploadList();

      try {
        try {
          await uploadFileViaWebSocket(item);
        } catch (wsErr) {
          if (state.isCancelled) throw wsErr;
          // Automatic fallback to chunked fetch() HTTP if WebSocket fails/drops
          await uploadSingleFileHttpFallback(item);
        }
        item.status = 'completed';
        item.uploadedBytes = item.size;
      } catch (err) {
        if (state.isCancelled) break;
        item.status = 'failed';
        item.error = err.message || 'Transfer failed';
        showError(item.error);
      }

      renderUploadList();
      updateProgressUI();
    }

    releaseWakeLock();
    state.isUploading = false;
    state.activeAbort = null;
    closeWebSocket();

    if (state.isCancelled) {
      setView('picker');
      return;
    }

    const failedCount = state.files.filter(f => f.status === 'failed').length;
    if (failedCount === 0) {
      const totalSize = state.files.reduce((acc, f) => acc + f.size, 0);
      el.completeTitle.textContent = 'Transfer Complete';
      el.completeDesc.textContent =
        `${state.files.length} file${state.files.length === 1 ? '' : 's'} received and SHA-256 verified on Android.`;
      el.completeMeta.textContent = `Total received: ${formatBytes(totalSize)}`;
      setView('complete');
    } else {
      el.progressTitle.textContent = `${failedCount} File${failedCount === 1 ? '' : 's'} Failed`;
      el.progressCurrentFile.textContent = 'Tap Retry to resume failed uploads';
      el.retryFailedBtn.classList.remove('hidden');
    }
  }

  function closeWebSocket() {
    if (state.activeWs) {
      try {
        state.activeWs.close();
      } catch (_) {}
      state.activeWs = null;
    }
  }

  function connectUploadWebSocket(transferId) {
    return new Promise((resolve, reject) => {
      const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const url = `${proto}//${window.location.host}/api/ws?token=${encodeURIComponent(token)}&transferId=${encodeURIComponent(transferId)}`;
      const ws = new WebSocket(url);
      ws.binaryType = 'arraybuffer';

      const timer = setTimeout(() => {
        try { ws.close(); } catch (_) {}
        reject(new Error('WebSocket connect timeout'));
      }, 6000);

      ws.onopen = () => {
        clearTimeout(timer);
        state.activeWs = ws;
        resolve(ws);
      };
      ws.onerror = () => {
        clearTimeout(timer);
        reject(new Error('WebSocket connection error'));
      };
    });
  }

  async function uploadFileViaWebSocket(item) {
    const ws = (state.activeWs && state.activeWs.readyState === WebSocket.OPEN)
      ? state.activeWs
      : await connectUploadWebSocket(state.transferId);

    el.statusBadge.textContent = 'WS';

    const startOffset = await new Promise((resolve, reject) => {
      const onMsg = (evt) => {
        if (typeof evt.data !== 'string') return;
        let data;
        try { data = JSON.parse(evt.data); } catch (_) { return; }
        if (data.fileId !== item.id) return;
        if (data.type === 'ready') {
          cleanup();
          resolve({ status: 'ready', offset: data.offset || 0 });
        } else if (data.type === 'completed') {
          cleanup();
          resolve({ status: 'completed' });
        } else if (data.type === 'verifying') {
          cleanup();
          resolve({ status: 'verifying' });
        } else if (data.type === 'error') {
          cleanup();
          reject(new Error(data.error || 'WebSocket rejected file'));
        }
      };
      const onClose = () => {
        cleanup();
        reject(new Error('WebSocket closed before ready'));
      };
      const cleanup = () => {
        ws.removeEventListener('message', onMsg);
        ws.removeEventListener('close', onClose);
      };
      ws.addEventListener('message', onMsg);
      ws.addEventListener('close', onClose);
      ws.send(JSON.stringify({ type: 'start', fileId: item.id }));
    });

    if (startOffset.status === 'completed') {
      item.uploadedBytes = item.size;
      updateProgressUI();
      return;
    }

    if (startOffset.status === 'verifying') {
      item.uploadedBytes = item.size;
      updateProgressUI();
      el.progressCurrentFile.textContent = `Verifying & saving ${truncateFilename(item.name, 22)} on Android…`;
      await waitForServerFinalization(item);
      return;
    }

    let lastServerBytes = startOffset.offset;
    const completionPromise = new Promise((resolve, reject) => {
      const onMsg = (evt) => {
        if (typeof evt.data !== 'string') return;
        let data;
        try { data = JSON.parse(evt.data); } catch (_) { return; }
        if (data.fileId && data.fileId !== item.id) return;

        if (data.type === 'ack') {
          const delta = (data.receivedBytes || 0) - lastServerBytes;
          if (delta > 0) {
            lastServerBytes = data.receivedBytes;
            recordSpeedBytes(delta);
          }
          item.uploadedBytes = Math.max(item.uploadedBytes, lastServerBytes);
          updateProgressUI();
        } else if (data.type === 'verifying') {
          const delta = item.size - lastServerBytes;
          if (delta > 0) recordSpeedBytes(delta);
          item.uploadedBytes = item.size;
          updateProgressUI();
          el.progressCurrentFile.textContent =
            `Verifying & saving ${truncateFilename(item.name, 22)} on Android…`;
        } else if (data.type === 'completed') {
          cleanup();
          resolve(data);
        } else if (data.type === 'error') {
          cleanup();
          reject(new Error(data.error || 'Upload error'));
        }
      };
      const onClose = () => {
        cleanup();
        reject(new Error('WebSocket disconnected mid-transfer'));
      };
      const cleanup = () => {
        ws.removeEventListener('message', onMsg);
        ws.removeEventListener('close', onClose);
      };
      ws.addEventListener('message', onMsg);
      ws.addEventListener('close', onClose);
    });
    // Prevent unhandled rejection if the send loop aborts before completionPromise resolves
    completionPromise.catch(() => {});

    let offset = startOffset.offset;
    item.uploadedBytes = offset;
    updateProgressUI();

    while (offset < item.size) {
      if (state.isCancelled) throw new Error('Cancelled');
      if (ws.readyState !== WebSocket.OPEN) {
        throw new Error('WebSocket disconnected');
      }

      // Backpressure: wait briefly while Safari socket buffer drains
      while (ws.bufferedAmount > WS_MAX_BUFFERED) {
        if (state.isCancelled || ws.readyState !== WebSocket.OPEN) {
          throw new Error(state.isCancelled ? 'Cancelled' : 'WebSocket disconnected');
        }
        await new Promise(r => setTimeout(r, 25));
      }

      const end = Math.min(item.size, offset + WS_FRAME_SIZE);
      if (offset === 0) {
        el.progressCurrentFile.textContent = `Reading ${truncateFilename(item.name, 22)}…`;
      }
      const frame = await readSliceAsUint8Array(item.file, offset, end);
      ws.send(frame);

      el.progressCurrentFile.textContent = `Sending ${truncateFilename(item.name, 24)}…`;
      offset = end;
      // Show smooth optimistic progress minus queued socket buffer
      const confirmedOrInFlight = Math.max(lastServerBytes, Math.min(item.size, offset - ws.bufferedAmount));
      const delta = confirmedOrInFlight - item.uploadedBytes;
      if (delta > 0) {
        item.uploadedBytes = confirmedOrInFlight;
        recordSpeedBytes(delta);
        updateProgressUI();
      }
    }

    await completionPromise;
  }

  async function uploadSingleFileHttpFallback(item) {
    el.statusBadge.textContent = 'HTTP';
    const chunkSize = HTTP_CHUNK_SIZE;
    const totalChunks = Math.max(1, Math.ceil(item.size / chunkSize));

    let startOffset = 0;
    try {
      const stResp = await fetch(
        `/api/upload/status?transferId=${encodeURIComponent(state.transferId)}&fileId=${encodeURIComponent(item.id)}`,
        { headers: authHeaders(), cache: 'no-store' }
      );
      if (stResp.ok) {
        const stData = await stResp.json();
        if (stData.status === 'completed') {
          item.uploadedBytes = item.size;
          updateProgressUI();
          return;
        }
        if (stData.status === 'verifying') {
          item.uploadedBytes = item.size;
          updateProgressUI();
          await waitForServerFinalization(item);
          return;
        }
        if (Number.isInteger(stData.receivedBytes) && stData.receivedBytes >= 0 && stData.receivedBytes < item.size) {
          startOffset = stData.receivedBytes;
          item.uploadedBytes = startOffset;
        }
      }
    } catch (_) {
      startOffset = 0;
    }

    let chunkIndex = Math.floor(startOffset / chunkSize);
    let offset = chunkIndex * chunkSize;
    let lastChunkResult = null;

    while (offset < item.size) {
      if (state.isCancelled) throw new Error('Cancelled');

      const end = Math.min(item.size, offset + chunkSize);
      el.progressCurrentFile.textContent =
        `Reading ${truncateFilename(item.name, 20)} (${chunkIndex + 1}/${totalChunks})…`;

      let chunkPayload;
      try {
        chunkPayload = await readSliceAsUint8Array(item.file, offset, end);
      } catch (readErr) {
        if (offset === 0 && !state.isCancelled) {
          el.progressCurrentFile.textContent = `Streaming ${truncateFilename(item.name, 22)} directly…`;
          lastChunkResult = await sendWholeFileWithFetch(state.transferId, item);
          offset = item.size;
          item.uploadedBytes = item.size;
          updateProgressUI();
          break;
        }
        throw readErr;
      }

      el.progressCurrentFile.textContent =
        `Sending ${truncateFilename(item.name, 20)} (${chunkIndex + 1}/${totalChunks})…`;

      let attempt = 0;
      while (true) {
        try {
          lastChunkResult = await sendChunkWithFetch({
            transferId: state.transferId,
            fileItem: item,
            payload: chunkPayload,
            chunkIndex,
            totalChunks,
            offset,
            totalSize: item.size
          });
          break;
        } catch (err) {
          attempt += 1;
          const msg = (err && err.message) ? err.message : '';
          const nonRetryable = state.isCancelled ||
            msg.includes('Session expired') ||
            msg.includes('File too large') ||
            msg.includes('storage is full');
          if (nonRetryable || attempt >= MAX_CHUNK_RETRIES) throw err;

          el.progressCurrentFile.textContent =
            `Retrying ${truncateFilename(item.name, 20)} (${attempt}/${MAX_CHUNK_RETRIES})…`;
          await new Promise(r => setTimeout(r, 1200 * attempt));
        }
      }

      const chunkDelta = (end - offset);
      offset = end;
      chunkIndex += 1;
      item.uploadedBytes = offset;
      recordSpeedBytes(chunkDelta);
      updateProgressUI();
    }

    if (lastChunkResult && lastChunkResult.status === 'verifying') {
      el.progressCurrentFile.textContent =
        `Verifying & saving ${truncateFilename(item.name, 22)} on Android…`;
      await waitForServerFinalization(item);
    }
  }

  async function sendChunkWithFetch({ transferId, fileItem, payload, chunkIndex, totalChunks, offset, totalSize }) {
    const controller = new AbortController();
    state.activeAbort = controller;
    const timeoutId = setTimeout(() => controller.abort(), FETCH_CHUNK_TIMEOUT_MS);

    try {
      const resp = await fetch('/api/upload/chunk', {
        method: 'POST',
        signal: controller.signal,
        headers: authHeaders({
          'Content-Type': 'application/octet-stream',
          'X-Transfer-Id': transferId,
          'X-File-Id': fileItem.id,
          'X-File-Name': encodeURIComponent(fileItem.name),
          'X-Mime-Type': fileItem.type || 'application/octet-stream',
          'X-Chunk-Index': String(chunkIndex),
          'X-Total-Chunks': String(totalChunks),
          'X-Offset': String(offset),
          'X-Total-Size': String(totalSize)
        }),
        body: payload
      });

      if (resp.status === 401 || resp.status === 403) {
        throw new Error('Session expired. Please scan the QR code again.');
      }
      if (resp.status === 413) throw new Error('File too large.');
      if (resp.status === 507) throw new Error('Android device storage is full.');
      if (!resp.ok) {
        const errData = await resp.json().catch(() => ({}));
        throw new Error(errData.error || `Chunk failed (${resp.status})`);
      }
      return await resp.json().catch(() => ({}));
    } catch (err) {
      if (err && err.name === 'AbortError') {
        throw new Error(state.isCancelled ? 'Transfer cancelled.' : 'Chunk timed out on Wi-Fi.');
      }
      throw err;
    } finally {
      clearTimeout(timeoutId);
      if (state.activeAbort === controller) state.activeAbort = null;
    }
  }

  async function sendWholeFileWithFetch(transferId, fileItem) {
    const controller = new AbortController();
    state.activeAbort = controller;
    const resp = await fetch('/api/upload/stream', {
      method: 'POST',
      signal: controller.signal,
      headers: authHeaders({
        'Content-Type': 'application/octet-stream',
        'X-Transfer-Id': transferId,
        'X-File-Id': fileItem.id,
        'X-File-Name': encodeURIComponent(fileItem.name),
        'X-Mime-Type': fileItem.type || 'application/octet-stream',
        'X-Total-Size': String(fileItem.size)
      }),
      body: fileItem.file
    });
    if (!resp.ok) {
      const errData = await resp.json().catch(() => ({}));
      throw new Error(errData.error || `Stream upload failed (${resp.status})`);
    }
    return await resp.json().catch(() => ({}));
  }

  async function waitForServerFinalization(item) {
    while (!state.isCancelled) {
      await new Promise(r => setTimeout(r, 450));
      if (state.isCancelled) throw new Error('Cancelled');

      const resp = await fetch(
        `/api/upload/status?transferId=${encodeURIComponent(state.transferId)}&fileId=${encodeURIComponent(item.id)}`,
        { headers: authHeaders(), cache: 'no-store' }
      );
      if (resp.status === 401 || resp.status === 403) {
        throw new Error('Session expired. Please scan the QR code again.');
      }
      if (!resp.ok) {
        throw new Error('Lost connection while verifying file.');
      }
      const st = await resp.json();
      if (st.status === 'completed') return st;
      if (st.status === 'failed') {
        throw new Error(st.error || 'Android verification or save failed.');
      }
    }
  }

  function readSliceAsUint8Array(file, start, end) {
    return new Promise((resolve, reject) => {
      let settled = false;
      const timer = setTimeout(() => {
        if (!settled) {
          settled = true;
          reject(new Error('iPhone took too long reading this video (it may still be downloading from iCloud).'));
        }
      }, SLICE_READ_TIMEOUT_MS);

      const finish = (err, bytes) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        if (err) reject(err);
        else resolve(bytes);
      };

      const slice = file.slice(start, end);
      if (typeof slice.arrayBuffer === 'function') {
        slice.arrayBuffer()
          .then(buf => finish(null, new Uint8Array(buf)))
          .catch(err => finish(err));
      } else {
        const reader = new FileReader();
        reader.onload = () => finish(null, new Uint8Array(reader.result));
        reader.onerror = () => finish(reader.error || new Error('Could not read file slice'));
        reader.readAsArrayBuffer(slice);
      }
    });
  }

  function updateProgressUI() {
    const totalBytes = state.files.reduce((acc, f) => acc + f.size, 0);
    const uploadedBytes = state.files.reduce((acc, f) => acc + Math.min(f.size, f.uploadedBytes || 0), 0);
    const pct = totalBytes > 0 ? Math.min(100, Math.round((uploadedBytes / totalBytes) * 100)) : 0;

    el.progressPct.textContent = `${pct}%`;
    el.progressFill.style.width = `${pct}%`;
    el.progressTrack.setAttribute('aria-valuenow', String(pct));
    el.statBytes.textContent = `${formatBytes(uploadedBytes)} / ${formatBytes(totalBytes)}`;

    const now = Date.now();
    const cutoff = now - 3000;
    const recent = state.speedSamples.filter(s => s.t >= cutoff);
    if (recent.length > 0) {
      const windowBytes = recent.reduce((acc, s) => acc + s.b, 0);
      const spanSec = Math.max(0.4, (now - recent[0].t) / 1000);
      const bps = windowBytes / spanSec;
      el.statSpeed.textContent = formatSpeed(bps);
      const remainingBytes = Math.max(0, totalBytes - uploadedBytes);
      el.statEta.textContent = bps > 0 ? formatEta(remainingBytes / bps) : '—';
    } else {
      el.statSpeed.textContent = '—';
      el.statEta.textContent = '—';
    }
  }

  function renderUploadList() {
    el.uploadFileList.innerHTML = '';
    for (const item of state.files) {
      const li = document.createElement('li');
      li.className = 'file-item';

      const thumb = document.createElement('div');
      thumb.className = 'file-thumb';
      if (item.previewUrl) {
        const img = document.createElement('img');
        img.src = item.previewUrl;
        img.alt = item.name;
        thumb.appendChild(img);
      } else {
        thumb.textContent = getFileIcon(item.type, item.name);
      }

      const meta = document.createElement('div');
      meta.className = 'file-meta';

      const nameEl = document.createElement('div');
      nameEl.className = 'file-name';
      nameEl.textContent = item.name;

      const detEl = document.createElement('div');
      detEl.className = 'file-details';
      detEl.textContent = item.error ? item.error : formatBytes(item.size);

      meta.appendChild(nameEl);
      meta.appendChild(detEl);

      const badge = document.createElement('span');
      badge.className = `file-status ${item.status}`;
      const labelMap = {
        pending: 'Waiting',
        uploading: 'Sending',
        completed: 'Saved',
        failed: 'Failed'
      };
      badge.textContent = labelMap[item.status] || item.status;

      li.appendChild(thumb);
      li.appendChild(meta);
      li.appendChild(badge);
      el.uploadFileList.appendChild(li);
    }
  }

  async function cancelActiveTransfer() {
    state.isCancelled = true;
    releaseWakeLock();
    if (state.approvalTimer) {
      clearTimeout(state.approvalTimer);
      state.approvalTimer = null;
    }
    if (state.activeAbort) {
      state.activeAbort.abort();
      state.activeAbort = null;
    }
    closeWebSocket();
    if (state.transferId && token) {
      try {
        await fetch(`/api/transfer/${encodeURIComponent(state.transferId)}/cancel`, {
          method: 'POST',
          headers: authHeaders()
        });
      } catch (_) {}
    }
    state.transferId = null;
    setView('picker');
  }

  el.dismissErrorBtn.addEventListener('click', clearError);
  el.mediaInput.addEventListener('change', (e) => {
    addFiles(e.target.files);
    e.target.value = '';
  });
  el.docsInput.addEventListener('change', (e) => {
    addFiles(e.target.files);
    e.target.value = '';
  });
  el.clearBtn.addEventListener('click', clearAllFiles);
  el.sendBtn.addEventListener('click', startTransferFlow);
  el.cancelApprovalBtn.addEventListener('click', cancelActiveTransfer);
  el.cancelUploadBtn.addEventListener('click', cancelActiveTransfer);
  el.retryFailedBtn.addEventListener('click', () => runUploads(true));
  el.sendMoreBtn.addEventListener('click', () => {
    clearAllFiles();
    state.transferId = null;
    setView('picker');
  });

  initTheme();
  renderSelection();
  checkReceiverStatus();
})();
