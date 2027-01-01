'use strict';
(() => {
  const $ = (selector) => document.querySelector(selector);
  const all = (selector) => [...document.querySelectorAll(selector)];
  const island = $('.island');
  const islandLens = $('#islandLens');
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const icon = (name) => `<svg aria-hidden="true"><use href="#${name}"/></svg>`;
  const text = (selector, value) => {
    const el = $(selector);
    if (el) el.textContent = value;
  };
  let zh = false;
  const t = (english, chinese) => (zh ? chinese : english);
  const translations = all('[data-zh]').map((node) => [node, node.innerHTML]);
  const labels = all('[data-label]').map((node) => [node, node.ariaLabel || node.getAttribute('aria-label')]);

  function refreshLens(el) {
    if (!el || !window.LiquidLens) return;
    requestAnimationFrame(() => window.LiquidLens.render(el));
  }

  function animate(node, frames, duration) {
    if (!motion.matches && node && node.animate) node.animate(frames, { duration, easing: 'ease-out' });
  }

  function morph(change) {
    const surface = $('.surface');
    const from = surface.getBoundingClientRect();
    change();
    if (motion.matches || !surface.animate) {
      refreshLens(islandLens);
      return;
    }
    surface.getAnimations().forEach((animation) => animation.cancel());
    const to = surface.getBoundingClientRect();
    if (!to.height || (from.width === to.width && from.height === to.height)) {
      refreshLens(islandLens);
      return;
    }
    const closing = island.classList.contains('closed');
    const response = closing ? 0.45 : from.width === to.width ? 0.38 : 0.42;
    const damping = closing ? 1 : 0.74;
    const w = Math.sqrt(1 - damping ** 2);
    const frames = Array.from({ length: 41 }, (_, i) => {
      const x = (2 * Math.PI * 1.25 * i) / 40;
      const decay =
        i === 40
          ? 0
          : Math.exp(-damping * x) * (closing ? 1 + x : Math.cos(w * x) + (damping / w) * Math.sin(w * x));
      return {
        transform: `scale(${1 + (from.width / to.width - 1) * decay},${1 + (from.height / to.height - 1) * decay})`,
      };
    });
    const anim = surface.animate(frames, response * 1250);
    anim.onfinish = () => refreshLens(islandLens);
  }

  function activate(tab) {
    const id = tab.dataset.panel;
    const panel = document.getElementById(id);
    const isIsland = island.contains(tab);
    const select = () => {
      for (const item of tab.parentElement.querySelectorAll('[role=tab]')) {
        item.setAttribute('aria-selected', String(item === tab));
        item.tabIndex = item === tab ? 0 : -1;
        const target = document.getElementById(item.dataset.panel);
        if (target) target.hidden = item !== tab;
      }
      if (isIsland) island.dataset.tab = id;
    };
    if (isIsland) {
      morph(select);
      if (id === 'music' && !musicSeen) {
        musicSeen = true;
        playing = !motion.matches;
        lastTick = performance.now();
      }
      updatePlayer();
    } else {
      select();
    }
    animate(
      panel,
      [
        { opacity: 0, transform: 'translateY(-4px)' },
        { opacity: 1, transform: 'none' },
      ],
      220,
    );
  }

  for (const group of all('[role=tablist]')) {
    const tabs = [...group.querySelectorAll('[role=tab]')];
    tabs.forEach((tab, index) => {
      tab.onclick = () => activate(tab);
      tab.onkeydown = (event) => {
        const n = tabs.length;
        const target = { ArrowRight: (index + 1) % n, ArrowLeft: (index + n - 1) % n, Home: 0, End: n - 1 }[
          event.key
        ];
        if (target === undefined) return;
        event.preventDefault();
        tabs[target].focus();
        activate(tabs[target]);
      };
    });
  }

  let open = true,
    peek = false,
    hoverReady = true,
    hoverTimer;
  document.addEventListener('pointermove', (event) => {
    if (!hoverReady && !island.contains(event.target)) hoverReady = true;
  });

  function expand(value, transient = false) {
    clearTimeout(hoverTimer);
    peek = transient;
    $('#toggle').setAttribute('aria-expanded', String(value));
    if (open === value) {
      updatePlayer();
      return;
    }
    if (!value) hoverReady = !island.matches(':hover');
    open = value;
    const refocus = island.contains(document.activeElement);
    morph(() => {
      island.classList.toggle('closed', !open);
      $('#expanded').hidden = !open;
      $('#wings').hidden = open;
    });
    const target = open ? $('#expanded') : $('#wings');
    animate(target, [{ opacity: 0 }, { opacity: 0, offset: 0.3 }, { opacity: 1 }], 320);
    updatePlayer();
    if (refocus && !transient)
      (open ? $('#expanded [aria-selected=true]') : $('#wings')).focus({ preventScroll: true });
  }

  function showTab(name) {
    island.hidden = false;
    activate($('#tab-' + name));
    expand(true);
  }
  function toggle() {
    if (island.hidden) {
      island.hidden = false;
      expand(true);
    } else expand(!open);
  }
  $('#toggle').onclick = toggle;
  $('#wings').onclick = () => expand(true);
  $('#lens').onclick = () => expand(false);
  island.onpointerenter = (event) => {
    clearTimeout(hoverTimer);
    if (hoverReady && !open && event.pointerType === 'mouse') hoverTimer = setTimeout(() => expand(true, true), 260);
  };
  island.onpointerleave = () => {
    clearTimeout(hoverTimer);
    if (peek) hoverTimer = setTimeout(() => expand(false), 300);
  };
  island.onpointerdown = () => {
    peek = false;
    clearTimeout(hoverTimer);
  };
  island.onkeydown = () => {
    peek = false;
  };
  $('.screen').onclick = (event) => {
    if (!event.target.closest('.island,button')) expand(false);
  };

  document.addEventListener('keydown', (event) => {
    if (event.repeat || event.target.matches('input:not([type=range])')) return;
    if (event.key === 'Escape' && open && (island.contains(document.activeElement) || island.matches(':hover')))
      expand(false);
    if (!event.metaKey) return;
    if (event.code === 'Space' && event.shiftKey) toggle();
    else if (event.altKey && event.code === 'Space') {
      island.hidden = !island.hidden;
      $('#toggle').setAttribute('aria-expanded', String(open && !island.hidden));
      updatePlayer();
    } else if (event.altKey && event.code === 'KeyV') showTab('clipboard');
    else return;
    event.preventDefault();
    $('#demo').scrollIntoView({ block: 'nearest' });
  });

  let swipeY;
  island.addEventListener(
    'touchstart',
    (event) => {
      swipeY = event.touches.length === 2 ? event.touches[0].clientY : null;
    },
    { passive: true },
  );
  island.addEventListener(
    'touchmove',
    (event) => {
      if (swipeY === null || event.touches.length !== 2) return;
      const dy = event.touches[0].clientY - swipeY;
      if (Math.abs(dy) > 22) {
        expand(dy > 0);
        swipeY = null;
      }
    },
    { passive: true },
  );
  island.addEventListener(
    'wheel',
    (event) => {
      if (event.ctrlKey || event.target.closest('.cards,#sessionRows') || Math.abs(event.deltaY) < 6) return;
      if (event.deltaY > 0 !== open) {
        event.preventDefault();
        expand(!open);
      }
    },
    { passive: false },
  );

  function theme(solid) {
    island.classList.toggle('solid', solid);
    $('#solidMode').setAttribute('aria-pressed', String(solid));
    $('#glassMode').setAttribute('aria-pressed', String(!solid));
    if (!solid) refreshLens(islandLens);
    animate($('.surface'), [{ opacity: 0.88 }, { opacity: 1 }], 220);
  }
  $('#glassMode').onclick = () => theme(false);
  $('#solidMode').onclick = () => theme(true);

  // Authentic AgentsPlugin state machine (PromptView + inline reply + PluginRowView states)
  let answer, customNote, activeSession, listVisible, pasted, archivedDone;
  const sessions = [
    {
      name: 'Claude Code',
      short: 'Claude',
      project: 'island4mac',
      cmd: 'swift build -c release',
      cli: 'claude',
      task: ['Tasks 3/5 · Verify Universal slices', '任务 3/5 · 校验通用架构切片'],
      baseSec: 12,
    },
    {
      name: 'Codex',
      short: 'Codex',
      project: 'IslandKit',
      cmd: 'swift test',
      cli: 'codex',
      task: ['Tasks 2/4 · Protocol serialization', '任务 2/4 · 协议序列化测试'],
      baseSec: 47,
    },
    {
      name: 'Gemini CLI',
      short: 'Gemini',
      project: 'plugins',
      cmd: 'git diff --stat',
      cli: 'gemini',
      task: ['Tasks 1/2 · Audit catalog SHA-256', '任务 1/2 · 核验插件目录校验和'],
      baseSec: 84,
    },
    {
      name: 'Cursor',
      short: 'Cursor',
      project: 'LyricsView',
      cmd: 'swift build',
      cli: 'cursor',
      task: ['Tasks 4/4 · Synced LRCLIB scroll', '任务 4/4 · LRCLIB 同步歌词'],
      baseSec: 132,
    },
    {
      name: 'ZCode',
      short: 'ZCode',
      project: 'clipboard',
      cmd: 'swift test --filter Clipboard',
      cli: 'zcode',
      task: ['Tasks 3/3 · Disk-backed image cache', '任务 3/3 · 磁盘图片缓存验证'],
      baseSec: 256,
    },
  ];
  let started = Date.now();

  function sessionState(i) {
    if (i === 0) {
      if (answer === 'deny') return 'failed';
      if (answer === 'allow' || answer === 'always') return 'done';
      if (answer === 'note') return 'working';
      return 'attention';
    }
    if (i === 1 || i === 2) return 'working';
    return 'done';
  }

  function stateSymbol(state) {
    if (state === 'attention') return 'hand';
    if (state === 'working') return 'ellipsis';
    if (state === 'done') return 'check-circle';
    return 'alert';
  }

  function statusLine(i) {
    if (i === 0) {
      if (answer === 'deny') return t('Permission denied', '已拒绝权限');
      if (answer === 'allow') return t('Approved · Build complete', '已允许 · 构建完成');
      if (answer === 'always') return t('Always allowed · Build complete', '始终允许 · 构建完成');
      if (answer === 'note') return t(`Redirected: "${customNote}"`, `已改派：「${customNote}」`);
      return t('Needs permission · Bash(swift build)', '需要权限 · Bash(swift build)');
    }
    if (i === 1) return t('Running swift test', '正在运行 swift test');
    if (i === 2) return t('Reviewing catalog diff', '正在审查目录变更');
    if (i === 3) return t('Build complete', '构建完成');
    return t('Tests passed', '测试全部通过');
  }

  function elapsed() {
    const seconds = Math.floor((Date.now() - started) / 1000);
    all('.row[data-session]').forEach((node) => {
      const i = Number(node.dataset.session);
      const s = sessions[i];
      const st = sessionState(i);
      const tEl = node.querySelector('time');
      if (tEl) {
        const secs = s.baseSec + (st === 'working' || st === 'attention' ? seconds : 0);
        tEl.textContent = `${s.short} · ${formatTime(secs)}`;
      }
    });
    text('#promptAge', `${12 + seconds}s`);
  }

  function terminal() {
    const s = sessions[activeSession];
    const st = sessionState(activeSession);
    text('#runner', s.name);
    text('#directory', s.project);
    text('#windowTitle', `${s.project} — zsh`);
    text('#cli', s.cli);
    text('#command', '❯ ' + (pasted || s.cmd));
    $('.run use').setAttribute('href', activeSession ? '#terminal' : '#claude');
    text(
      '#promptTitle',
      t(`${s.project} · ${s.name} needs permission`, `${s.project} · ${s.name} 需要授权`),
    );
    text('#promptCmd', s.cmd);
    $('#agentReply').placeholder = t(
      'Or tell Claude Code what to do instead, then Return',
      '或者直接告诉 Claude Code 改做什么，按回车发送',
    );

    const msg = pasted ? t('Pasted from Clipboard', '已从剪贴板粘贴') : statusLine(activeSession);
    const prefix = pasted
      ? '✓ '
      : st === 'attention' || st === 'working'
        ? '● '
        : st === 'failed'
          ? '✕ '
          : '✓ ';
    text('#result', prefix + msg);
    $('#result').style.color = pasted
      ? '#90caf9'
      : st === 'attention'
        ? '#ffd60a'
        : st === 'working'
          ? '#ff9f0a'
          : st === 'failed'
            ? '#ff6961'
            : '#30d158';

    const wings = $('#wings');
    const cState = sessionState(activeSession);
    wings.classList.remove('is-done', 'is-working', 'is-failed');
    if (cState === 'done') wings.classList.add('is-done');
    else if (cState === 'working') wings.classList.add('is-working');
    else if (cState === 'failed') wings.classList.add('is-failed');
    $('.compact-agent use').setAttribute('href', '#' + stateSymbol(cState));
    text(
      '#compactStatus',
      activeSession
        ? s.short
        : answer === 'deny'
          ? t('Denied', '已拒绝')
          : answer === 'allow' || answer === 'always'
            ? t('Done', '完成')
            : answer === 'note'
              ? t('Running', '运行中')
              : t('Ask +4', '待批 +4'),
    );
  }

  function renderSessionRows(container, hideFinished) {
    container.replaceChildren();
    sessions.forEach((s, i) => {
      const st = sessionState(i);
      if (hideFinished && st === 'done') return;
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `row island-tile state-${st}`;
      btn.dataset.session = String(i);
      btn.innerHTML = `<svg class="state-glyph" aria-hidden="true"><use href="#${stateSymbol(st)}"/></svg><div class="row-copy"><strong></strong><span class="row-status"></span><span class="row-sub"></span></div><time></time>`;
      btn.querySelector('strong').textContent = `${s.project} · ${s.name}`;
      btn.querySelector('.row-status').textContent = statusLine(i);
      btn.querySelector('.row-sub').textContent = t(s.task[0], s.task[1]);
      container.append(btn);
    });
  }

  function sessionList() {
    renderSessionRows($('#sessionRows'), archivedDone);
    renderSessionRows($('#overview'), false);
    $('#sessionView').hidden = !listVisible;
    $('#prompt').hidden = listVisible;
    $('#sessions').setAttribute('aria-expanded', String(listVisible));
    $('#clearDone').disabled = archivedDone;
    elapsed();
    terminal();
    schedule();
    refreshLens($('#queueLens'));
  }

  function focusSession(i) {
    activeSession = i;
    pasted = '';
    listVisible = i !== 0;
    if (!i) {
      answer = '';
      customNote = '';
    }
    showTab('agents');
    sessionList();
    animate($('.console'), [{ transform: 'translateY(4px)' }, { transform: 'none' }], 220);
  }

  $('#sessions').onclick = () => {
    listVisible = true;
    sessionList();
  };
  $('#backToPrompt').onclick = () => {
    listVisible = false;
    sessionList();
  };
  $('#clearDone').onclick = () => {
    archivedDone = true;
    sessionList();
  };
  for (const panel of [$('#overview'), $('#sessionRows')]) {
    panel.onclick = (event) => {
      const row = event.target.closest('.row');
      if (!row) return;
      focusSession(Number(row.dataset.session));
      $('#demo').scrollIntoView({ block: 'nearest' });
    };
  }
  $('#retry').onclick = () => {
    focusSession(0);
    $('#demo').scrollIntoView({ block: 'center' });
  };

  for (const button of all('[data-answer]')) {
    button.onclick = () => {
      answer = button.dataset.answer;
      activeSession = 0;
      pasted = '';
      listVisible = true;
      sessionList();
      $('#sessionRows').scrollTop = 0;
      animate(
        $('#result'),
        [
          { opacity: 0, transform: 'translateY(4px)' },
          { opacity: 1, transform: 'none' },
        ],
        220,
      );
    };
  }

  $('#replyForm').onsubmit = (event) => {
    event.preventDefault();
    const note = $('#agentReply').value.trim();
    if (!note) return;
    customNote = note;
    answer = 'note';
    activeSession = 0;
    pasted = '';
    $('#agentReply').value = '';
    listVisible = true;
    sessionList();
    animate(
      $('#result'),
      [
        { opacity: 0, transform: 'translateY(4px)' },
        { opacity: 1, transform: 'none' },
      ],
      220,
    );
  };

  // Authentic ExpandedMusicView (silent preview, 2-line synced lyrics, 0 Hz when paused)
  const tracks = [
    [
      'Afterglow',
      'June Atlas',
      207,
      [
        'The last train clears the bay',
        'We keep the sunset in our sleeves',
        'Blue shadows on the water',
        'A little daylight underneath',
      ],
    ],
    [
      'Northbound',
      'The Pines',
      184,
      [
        'We took the road above the snow',
        'The pines were leaning into June',
        'Our little map was folded wrong',
        'But every turn was something new',
      ],
    ],
    [
      'Quiet Hours',
      'Kestrel Tape',
      242,
      [
        'Windows open to the night',
        'Sodium glow along the rail',
        'All our little satellites',
        'Holding steady in the dark',
      ],
    ],
  ];
  let musicSeen, playing, trackIndex, position, lastTick, timer;
  const seek = $('#seek');
  function formatTime(seconds) {
    return Math.floor(seconds / 60) + ':' + String(Math.floor(seconds % 60)).padStart(2, '0');
  }
  function progress() {
    const [, , duration, lines] = tracks[trackIndex];
    seek.max = duration;
    seek.value = Math.floor(position);
    seek.style.setProperty('--progress', (100 * position) / duration + '%');
    text('#elapsed', formatTime(position));
    text('#duration', formatTime(duration));
    const idx = Math.floor(position / 5) % lines.length;
    const line = lines[idx];
    const nextLine = lines[(idx + 1) % lines.length];
    if ($('#lyrics').textContent !== line) {
      text('#lyrics', line);
      text('#lyricsNext', nextLine);
      animate(
        $('#lyrics'),
        [
          { opacity: 0, transform: 'translateY(4px)' },
          { opacity: 1, transform: 'none' },
        ],
        240,
      );
    }
  }
  function tick() {
    const now = performance.now();
    if (playing && lastTick != null) position += (now - lastTick) / 1000;
    lastTick = now;
    if (position >= tracks[trackIndex][2]) changeTrack(1);
    else progress();
  }
  function schedule() {
    clearInterval(timer);
    if (document.hidden || island.hidden) return;
    if (playing && open && island.dataset.tab === 'music') timer = setInterval(tick, 500);
    else if (open && island.dataset.tab === 'agents') timer = setInterval(elapsed, 1000);
  }
  function updatePlayer() {
    const music = island.dataset.tab === 'music';
    island.dataset.track = String(trackIndex);
    island.classList.toggle('playing', playing && music && !document.hidden);
    $('.compact-music').hidden = !music;
    $('.compact-agent').hidden = music;
    $('.mini').hidden = !music || open || island.hidden;
    for (const button of all('.playback')) {
      button.setAttribute('aria-label', playing ? t('Pause', '暂停') : t('Play', '播放'));
      button.title = button.getAttribute('aria-label');
      button.querySelector('use').setAttribute('href', playing ? '#pause' : '#play');
    }
    text(
      '#toggle span',
      open && !island.hidden ? t('Collapse notch', '收起灵动岛') : t('Expand notch', '展开灵动岛'),
    );
    text('#track', tracks[trackIndex][0]);
    text('#artist', tracks[trackIndex][1]);
    progress();
    schedule();
  }
  function changeTrack(delta) {
    trackIndex = (trackIndex + tracks.length + delta) % tracks.length;
    position = 0;
    lastTick = performance.now();
    updatePlayer();
  }
  $('#previous').onclick = () => changeTrack(-1);
  $('#next').onclick = () => changeTrack(1);
  all('.playback').forEach((button) => {
    button.onclick = () => {
      tick();
      playing = !playing;
      updatePlayer();
    };
  });
  seek.oninput = () => {
    position = Number(seek.value);
    lastTick = performance.now();
    progress();
  };
  document.addEventListener('visibilitychange', updatePlayer);
  motion.addEventListener('change', () => {
    if (motion.matches) playing = false;
    updatePlayer();
  });

  // Authentic PluginCardView for Clipboard & Files
  let files, cleared;
  const snippets = [
    ['Safari', 'safari', '↗', 1, 'github.com/pixelpsyche/island4mac'],
    ['Terminal', 'term', '❯', 3, 'swift build -c release'],
    ['Notes', 'notes', '≡', 8, 'Review Liquid Glass notch curve'],
  ];
  function clipboard() {
    const cards = $('#clipboard .cards');
    text('#paste', pasted ? t('✓ Pasted into Terminal', '✓ 已粘贴至终端') : t('Click a card to paste', '点击卡片即可粘贴'));
    $('#clearClips').textContent = cleared ? t('Restore samples', '恢复示例') : t('Clear', '清空');
    if (cleared) {
      cards.innerHTML = `<span class="empty">${t('Clipboard empty', '剪贴板为空')}</span>`;
      text('#paste', '');
      return;
    }
    cards.replaceChildren();
    snippets.forEach(([app, cls, glyph, age, snippet], index) => {
      const name = t(app, ['Safari', '终端', '备忘录'][index]);
      const value = zh && index === 2 ? '检查 Liquid Glass 刘海弧度' : snippet;
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'card island-tile';
      btn.innerHTML = `<div class="card-head"><i class="card-app ${cls}">${glyph}</i><span class="card-title"></span><span class="card-age"></span></div><div class="card-well island-inset"><span class="card-snippet"></span></div>`;
      btn.querySelector('.card-title').textContent = name;
      btn.querySelector('.card-age').textContent = `${age}${t('m ago', ' 分钟前')}`;
      btn.querySelector('.card-snippet').textContent = value;
      btn.onclick = () => {
        pasted = value;
        terminal();
        text('#paste', t('✓ Pasted into Terminal', '✓ 已粘贴至终端'));
        animate($('#command'), [{ opacity: 0.2 }, { opacity: 1 }], 220);
      };
      cards.append(btn);
    });
  }
  $('#clearClips').onclick = () => {
    cleared = !cleared;
    pasted = '';
    clipboard();
    terminal();
  };

  function shelf() {
    const cards = $('#files .cards');
    cards.replaceChildren();
    $('#clearFiles').disabled = !files.length;
    if (!files.length) {
      cards.innerHTML = `<span class="empty">${t('Drop files here', '将文件拖到这里')}</span>`;
      return;
    }
    files.forEach(([name, size], index) => {
      const card = document.createElement('div');
      card.className = 'card island-tile';
      const isFolder = size === 'Folder';
      card.innerHTML = `<div class="card-head"><span class="card-title"></span><span class="card-age"></span></div><div class="card-well file-well island-inset">${icon(isFolder ? 'folder' : 'doc')}<button type="button" class="card-remove island-inset">${icon('x')}</button></div>`;
      card.querySelector('.card-title').textContent = name;
      card.querySelector('.card-age').textContent = isFolder ? t('Folder', '文件夹') : size;
      card.title = name;
      const remove = card.querySelector('.card-remove');
      remove.setAttribute('aria-label', t('Remove ', '移除 ') + name);
      remove.onclick = () => {
        files.splice(index, 1);
        shelf();
      };
      cards.append(card);
    });
  }

  function addFiles(entries) {
    const seen = new Set(files.map(([n]) => n));
    for (const entry of entries) {
      if (!seen.has(entry[0])) files.unshift(entry);
    }
    showTab('files');
    shelf();
    $('#files .cards').scrollLeft = 0;
    animate(
      $('#files .card'),
      [{ transform: 'scale(.9)' }, { transform: 'scale(1.03)' }, { transform: 'none' }],
      260,
    );
  }
  let sampleIndex;
  $('#add').onclick = () => addFiles([[`Archive-${++sampleIndex}.dmg`, '3.5 MB']]);
  $('#clearFiles').onclick = () => {
    files = [];
    shelf();
  };
  all('.sample').forEach((sample) => {
    const name = sample.textContent.trim();
    const size = name === 'Design' ? 'Folder' : '8.9 KB';
    sample.onclick = () => addFiles([[name, size]]);
    sample.ondragstart = (event) => event.dataTransfer.setData('text/plain', name);
  });
  const screen = $('.screen');
  screen.ondragover = (event) => {
    event.preventDefault();
    island.classList.add('drag');
    if (!open || island.dataset.tab !== 'files') showTab('files');
  };
  screen.ondragleave = (event) => {
    if (!screen.contains(event.relatedTarget)) island.classList.remove('drag');
  };
  screen.ondrop = (event) => {
    event.preventDefault();
    island.classList.remove('drag');
    const dropped = [...event.dataTransfer.files].map((f) => [f.name, `${Math.max(1, Math.round(f.size / 1024))} KB`]);
    const sample = event.dataTransfer.getData('text/plain');
    if (dropped.length) addFiles(dropped);
    else if (sample) addFiles([[sample, sample === 'Design' ? 'Folder' : '8.9 KB']]);
  };

  // Authentic PluginsSettingsView (version · status · Bundled / Sleeping 0 MB)
  const plugins = [
    ['Agents', 'terminal', '智能体', '1.2.0'],
    ['Music', 'note', '音乐', '1.0.0'],
    ['Clipboard', 'clip', '剪贴板', '1.0.0'],
    ['Files', 'folder', '文件', '1.0.0'],
    ['Battery', 'battery', '电池', '1.0.0', 'Mac and Bluetooth batteries', 'Mac 和蓝牙设备电量'],
    ['Timer', 'clock', '计时器', '1.0.0', 'Countdown presets', '倒计时预设'],
    ['System', 'activity', '系统', '1.0.0', 'CPU, memory and network', 'CPU、内存与网络'],
    ['Storage', 'box', '存储', '1.0.0', 'Inspect System Data', '查看系统数据'],
    ['Notes', 'clip', '便笺', '1.0.0', 'Text, links and files', '文字、链接和文件'],
    ['Wi-Fi Helper', 'wifi', 'Wi-Fi 助手', '1.0.0', 'Find captive portals', '检测网络登录页'],
    ['GitHub Status', 'github', 'GitHub 状态', '1.0.0', 'GitHub service health', 'GitHub 服务运行状况'],
    ['Clash', 'globe', 'Clash', '1.0.0', 'Modes, rules and nodes', '模式、规则和节点'],
  ];
  const installed = new Map([
    [0, true],
    [1, true],
    [2, true],
    [3, true],
  ]);
  const search = $('#search');
  function settings() {
    const query = search.value.trim().toLowerCase();
    search.placeholder = t('Search', '搜索');
    $('#installed').replaceChildren();
    $('#available').replaceChildren();
    plugins.forEach(([en, symbol, cn, ver, description, summary], index) => {
      const added = installed.has(index);
      if (!added && !(en + cn).toLowerCase().includes(query)) return;
      const name = t(en, cn);
      const item = document.createElement('div');
      item.className = 'module';
      const on = installed.get(index);
      const stateText = !on
        ? t('Disabled', '已停用')
        : index < 4
          ? t('Running · Bundled', '运行中 · 内置')
          : t('Sleeping · 0 MB', '休眠 · 0 MB');
      const detail = added ? `${ver} · ${stateText}` : t(description, summary);
      item.innerHTML = `${icon(symbol)}<span>${name}<small>${detail}</small></span><button type="button"></button>`;
      const button = item.querySelector('button');
      button.id = 'module-' + index;
      if (added) {
        button.setAttribute('role', 'switch');
        button.setAttribute('aria-label', name);
        button.setAttribute('aria-checked', String(on));
      } else {
        button.textContent = t('Install', '安装');
        button.setAttribute('aria-label', button.textContent + ' ' + name);
      }
      button.onclick = () => {
        installed.set(index, !installed.get(index));
        settings();
        $('#' + button.id).focus({ preventScroll: true });
        $('#' + button.id).scrollIntoView({ block: 'nearest' });
      };
      $(added ? '#installed' : '#available').append(item);
    });
    if (!$('#available').childElementCount)
      text(
        '#available',
        installed.size === plugins.length ? t('All installed', '已全部安装') : t('No matches', '无匹配项'),
      );
  }
  search.oninput = settings;

  let count = 0,
    action;
  function example() {
    const title = t(`Taps · ${count}`, `点按了 ${count} 次`);
    text('#count span', title);
    const input = action
      ? JSON.stringify({ type: 'action', id: action })
      : JSON.stringify({ type: 'visible', tab: true });
    const list = JSON.stringify({ type: 'list', rows: [{ id: 'tap', title, symbol: 'hand.tap' }] });
    const buttons = JSON.stringify({
      type: 'buttons',
      buttons: [{ id: 'reset', title: t('Reset', '重置') }],
    });
    text('#jsonCode', `stdin ↓\n${input}\n\nstdout ↑\n${list}\n${buttons}`);
  }
  $('#count').onclick = () => {
    count++;
    action = 'tap';
    example();
  };
  $('#zero').onclick = () => {
    count = 0;
    action = 'reset';
    example();
  };

  let copyTimer;
  $('#copyBrew').onclick = async () => {
    const code = $('.brew code');
    clearTimeout(copyTimer);
    try {
      await navigator.clipboard.writeText(code.textContent);
      text('#copied', t('Copied to clipboard', '已复制到剪贴板'));
    } catch {
      const range = document.createRange();
      range.selectNodeContents(code);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
      text('#copied', t('Press ⌘C to copy the highlighted command.', '请按 ⌘C 复制选中的命令。'));
    }
    copyTimer = setTimeout(() => text('#copied', ''), 2600);
  };

  // Macro 3D oblique showcase interactivity + subtle smoked-crystal parallax
  const macroDetails = [
    {
      log: [
        ['Read <code>app.yml</code>', '读取 <code>app.yml</code>'],
        ['Run <code>lipo -info island4mac</code> (arm64 + x86_64)', '校验 <code>lipo -info island4mac</code>（arm64 + x86_64）'],
        ['78 tests passed on <code>macos-26-intel</code>', '78 项测试在 <code>macos-26-intel</code> 全部通过'],
      ],
      cooked: ['Cooked for 38s', '耗时 38 秒完成'],
      prompt: 'xcodebuild test -scheme island4mac',
    },
    {
      log: [
        ['Read <code>IslandBackground.swift</code>', '读取 <code>IslandBackground.swift</code>'],
        ['Unmount <code>NSGlassEffectView</code> on collapse', '折叠自动卸载 <code>NSGlassEffectView</code>'],
        ['Verified <code>phys_footprint</code> 23.2 MB · 0 leaks', '实测 <code>phys_footprint</code> 23.2 MB · 0 泄漏'],
      ],
      cooked: ['Cooked for 14s', '耗时 14 秒完成'],
      prompt: 'swift test --filter MemoryLifecycleTests',
    },
    {
      log: [
        ['Attached Apple <code>leaks</code> to running app', '使用 Apple <code>leaks</code> 挂载运行态进程'],
        ['Sent 50 live hook events over <code>hook.sock</code>', '经 <code>hook.sock</code> 发送 50 次实时事件'],
        ['0 leaks for 0 total leaked bytes · FDs 59 → 59', '0 leaks for 0 total leaked bytes · FD 59 → 59'],
      ],
      cooked: ['Cooked for 22s', '耗时 22 秒完成'],
      prompt: 'leaks island4mac && footprint island4mac',
    },
    {
      log: [
        ['Developer ID Application: Pixel Psyche LLC', 'Developer ID 签名：Pixel Psyche LLC'],
        ['<code>xcrun notarytool submit</code> · Accepted', '<code>xcrun notarytool submit</code> · 已通过公证'],
        ['Stapled <code>island4mac-2.0.1.dmg</code> (3.5 MB)', '已装订 <code>island4mac-2.0.1.dmg</code>（3.5 MB）'],
      ],
      cooked: ['Cooked for 51s', '耗时 51 秒完成'],
      prompt: 'spctl -a -vvv /Applications/island4mac.app',
    },
  ];
  let macroIndex = 1;
  function renderMacro() {
    const item = macroDetails[macroIndex];
    all('.macro-row').forEach((row, i) => {
      const on = i === macroIndex;
      row.classList.toggle('is-active', on);
      row.setAttribute('aria-pressed', String(on));
    });
    const logEl = $('#macroLog');
    if (logEl) logEl.innerHTML = item.log.map(([en, cn]) => `<li>${t(en, cn)}</li>`).join('');
    const cookedEl = $('#macroCooked');
    if (cookedEl) cookedEl.innerHTML = `<span>✳</span> ${t(item.cooked[0], item.cooked[1])}`;
    text('#macroPrompt', item.prompt);
  }
  all('.macro-row').forEach((row) => {
    row.onclick = () => {
      macroIndex = Number(row.dataset.macro);
      renderMacro();
    };
  });

  const crystalBox = $('.crystal-showcase');
  const crystalImg = $('#crystalCubes');
  if (crystalBox && crystalImg) {
    crystalBox.addEventListener(
      'pointermove',
      (e) => {
        if (motion.matches) return;
        const r = crystalBox.getBoundingClientRect();
        const nx = (e.clientX - r.left) / r.width - 0.5;
        const ny = (e.clientY - r.top) / r.height - 0.5;
        crystalImg.style.transform = `translate3d(${(-nx * 14).toFixed(1)}px, ${(-ny * 10).toFixed(1)}px, 0) scale(1.015)`;
      },
      { passive: true },
    );
    crystalBox.addEventListener('pointerleave', () => {
      crystalImg.style.transform = '';
    });
  }

  // Adapt floating crystal nav pill tone when scrolling across obsidian showcases
  const navPill = $('.nav-pill');
  const darkBands = all('.macro-showcase, .crystal-showcase');
  if (navPill && darkBands.length) {
    let navRaf = 0;
    const syncNavTone = () => {
      navRaf = 0;
      const nr = navPill.getBoundingClientRect();
      const midY = nr.top + nr.height * 0.5;
      const overDark = darkBands.some((b) => {
        const r = b.getBoundingClientRect();
        return midY >= r.top && midY <= r.bottom;
      });
      navPill.classList.toggle('on-dark', overDark);
    };
    const scheduleNavSync = () => {
      if (!navRaf) navRaf = requestAnimationFrame(syncNavTone);
    };
    window.addEventListener('scroll', scheduleNavSync, { passive: true });
    window.addEventListener('resize', scheduleNavSync, { passive: true });
    syncNavTone();
  }

  function language(chinese) {
    zh = chinese;
    document.documentElement.lang = zh ? 'zh-CN' : 'en';
    document.title = t('island4mac — Dynamic Island for Mac', 'island4mac — Mac 上的灵动岛');
    for (const [node, english] of translations) {
      if (zh) node.textContent = node.dataset.zh;
      else node.innerHTML = english;
    }
    for (const [node, english] of labels) node.setAttribute('aria-label', t(english, node.dataset.label));
    text('#copied', '');
    sessionList();
    updatePlayer();
    all('aside div').forEach((item, index) => {
      const symbols = ['controls', 'glass', 'grid', 'box', 'note', 'keyboard', 'terminal', 'info'];
      item.insertAdjacentHTML('afterbegin', icon(symbols[index]));
    });
    clipboard();
    shelf();
    settings();
    example();
    renderMacro();
    all('.liquid-lens').forEach((el) => refreshLens(el));
    animate($('.pitch'), [{ opacity: 0.65 }, { opacity: 1 }], 180);
  }
  $('#language').onclick = () => {
    language(!zh);
    try {
      localStorage.setItem('island4mac.language', document.documentElement.lang);
    } catch {}
  };

  function reset() {
    answer = customNote = pasted = '';
    listVisible = archivedDone = cleared = playing = musicSeen = false;
    started = Date.now();
    activeSession = trackIndex = sampleIndex = 0;
    position = 42;
    lastTick = null;
    files = [
      ['AppIcon.png', '142 KB'],
      ['IslandKit.swift', '6.4 KB'],
    ];
    showTab('agents');
    sessionList();
    theme(false);
    clipboard();
    shelf();
  }
  $('#restart').onclick = reset;
  reset();

  let preferred = navigator.language;
  try {
    preferred = localStorage.getItem('island4mac.language') || preferred;
  } catch {}
  language(/^zh/i.test(preferred));
})();
