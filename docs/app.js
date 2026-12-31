'use strict';
(() => {
  const $ = (selector) => document.querySelector(selector);
  const all = (selector) => [...document.querySelectorAll(selector)];
  const island = $('.island');
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const icon = (name) => `<svg aria-hidden="true"><use href="#${name}"/></svg>`;
  const text = (selector, value) => {
    $(selector).textContent = value;
  };
  let zh = false;
  const t = (english, chinese) => (zh ? chinese : english);
  const translations = all('[data-zh]').map((node) => [node, node.innerHTML]);
  const labels = all('[data-label]').map((node) => [node, node.ariaLabel || node.getAttribute('aria-label')]);

  function animate(node, frames, duration) {
    if (!motion.matches && node.animate) node.animate(frames, { duration, easing: 'ease-out' });
  }

  // Sample the damped spring at the native response time. Only the backing surface
  // scales, so the camera stays fixed and type never stretches during resizing.
  function morph(change) {
    const surface = $('.surface');
    const from = surface.getBoundingClientRect();
    change();
    if (motion.matches || !surface.animate) return;
    surface.getAnimations().forEach((animation) => animation.cancel());
    const to = surface.getBoundingClientRect();
    if (!to.height || (from.width === to.width && from.height === to.height)) return;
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
    surface.animate(frames, response * 1250);
  }

  function activate(tab) {
    const id = tab.getAttribute('aria-controls');
    const panel = document.getElementById(id);
    const isIsland = island.contains(tab);
    const select = () => {
      for (const item of tab.parentElement.querySelectorAll('[role=tab]')) {
        item.setAttribute('aria-selected', item === tab);
        item.tabIndex = item === tab ? 0 : -1;
        document.getElementById(item.getAttribute('aria-controls')).hidden = item !== tab;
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
    } else select();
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
  // Replacing the lens with the wings can generate a fresh pointerenter
  // under a stationary mouse. Wait for a real exit before peeking again.
  document.addEventListener('pointermove', (event) => {
    if (!hoverReady && !island.contains(event.target)) hoverReady = true;
  });
  function expand(value, transient = false) {
    clearTimeout(hoverTimer);
    peek = transient;
    $('#toggle').setAttribute('aria-expanded', value);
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
    if (
      event.key === 'Escape' &&
      open &&
      (island.contains(document.activeElement) || island.matches(':hover'))
    )
      expand(false);
    if (!event.metaKey) return;
    if (event.code === 'Space' && event.shiftKey) toggle();
    else if (event.altKey && event.code === 'Space') {
      island.hidden = !island.hidden;
      $('#toggle').setAttribute('aria-expanded', open && !island.hidden);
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
    $('#solidMode').setAttribute('aria-pressed', solid);
    $('#glassMode').setAttribute('aria-pressed', !solid);
    animate($('.surface'), [{ opacity: 0.86 }, { opacity: 1 }], 220);
  }
  $('#glassMode').onclick = () => theme(false);
  $('#solidMode').onclick = () => theme(true);

  // The permission and the terminal share the same simulated session.
  let answer, activeSession, listVisible, pasted;
  const sessions = [
    ['Claude Code', 'island4mac', 'swift build -c release', 'claude'],
    ['Codex', 'IslandKit', 'swift test', 'codex'],
    ['Gemini CLI', 'plugins', 'git diff --stat', 'gemini'],
    ['Cursor', 'LyricsView', 'swift build', 'cursor'],
    ['ZCode', 'clipboard', 'swift test --filter Clipboard', 'zcode'],
  ];
  let started = Date.now();
  function status(i) {
    return [
      {
        deny: t('Permission denied', '已拒绝'),
        allow: t('Approved · Build complete', '已允许 · 构建完成'),
        always: t('Always allowed · Build complete', '始终允许 · 构建完成'),
      }[answer] || t('Waiting for approval', '等待授权'),
      t('Running tests', '正在运行测试'),
      t('Reviewing changes', '正在审查更改'),
      t('Build complete', '构建完成'),
      t('Tests passed', '测试通过'),
    ][i];
  }
  function elapsed() {
    const seconds = Math.floor((Date.now() - started) / 1000);
    all('.row time').forEach((node, i) => {
      const index = i % 5;
      node.textContent = formatTime(
        [12, 47, 84, 132, 256][index] + (index > 2 || (!index && answer) ? 0 : seconds),
      );
    });
  }
  function terminal() {
    const [name, project, command, cli] = sessions[activeSession];
    text('#runner', name);
    text('#directory', project);
    text('#windowTitle', project + ' — zsh');
    text('.agent-head strong', name);
    text('#project', project);
    $('.agent-head use').setAttribute('href', activeSession ? '#terminal' : '#claude');
    text('#cli', cli);
    text('#command', '❯ ' + (pasted || command));
    $('.run use').setAttribute('href', activeSession ? '#terminal' : '#claude');
    const pending = !answer && !activeSession;
    const message = pasted ? t('Pasted from Clipboard', '已从剪贴板粘贴') : status(activeSession);
    text(
      '#result',
      (pasted
        ? '✓ '
        : pending || [1, 2].includes(activeSession)
          ? '● '
          : !activeSession && answer === 'deny'
            ? '✕ '
            : '✓ ') + message,
    );
    $('#result').style.color = pasted
      ? '#94c9ff'
      : pending
        ? ''
        : !activeSession && answer === 'deny'
          ? '#ff9589'
          : '#86e4b0';
    $('.compact-agent use').setAttribute('href', activeSession ? '#terminal' : '#claude');
    text(
      '#compactStatus',
      activeSession
        ? name
        : answer
          ? answer === 'deny'
            ? t('Denied', '已拒绝')
            : t('Done', '完成')
          : t('Ask +4', '待批 +4'),
    );
  }
  function sessionList() {
    const rows = sessions
      .map(
        ([name, project], i) =>
          `<button class="row" data-session="${i}">${icon(i ? 'terminal' : 'claude')}<span>${project} · ${name}<small>${status(i)}</small></span><time></time></button>`,
      )
      .join('');
    $('#overview').innerHTML = $('#sessionRows').innerHTML = rows;
    $('#sessionRows').hidden = !listVisible;
    $('#sessions').setAttribute('aria-expanded', listVisible);
    $('#prompt').hidden = listVisible;
    elapsed();
    terminal();
    schedule();
  }
  function focusSession(i) {
    activeSession = i;
    pasted = '';
    listVisible = i !== 0;
    if (!i) answer = '';
    showTab('agents');
    sessionList();
    animate($('.console'), [{ transform: 'translateY(5px)' }, { transform: 'none' }], 230);
  }
  $('#sessions').onclick = () => {
    if (listVisible) focusSession(0);
    else {
      listVisible = true;
      sessionList();
    }
  };
  for (const panel of [$('#overview'), $('#sessionRows')]) {
    panel.onclick = (event) => {
      const row = event.target.closest('.row');
      if (!row) return;
      focusSession(Number(row.dataset.session));
      $('#demo').scrollIntoView({ block: 'nearest' });
      (listVisible ? $('#sessionRows').children[activeSession] : $('#sessions')).focus({
        preventScroll: true,
      });
    };
  }
  $('#retry').onclick = () => {
    focusSession(0);
    $('#demo').scrollIntoView({ block: 'center' });
    $('#sessions').focus({ preventScroll: true });
  };
  for (const button of all('[data-answer]')) {
    button.onclick = () => {
      answer = button.dataset.answer;
      activeSession = 0;
      pasted = '';
      listVisible = true;
      sessionList();
      $('#sessionRows').scrollTop = 0;
      $('#sessionRows button').focus({ preventScroll: true });
      animate(
        $('#result'),
        [
          { opacity: 0, transform: 'translateY(4px)' },
          { opacity: 1, transform: 'none' },
        ],
        240,
      );
    };
  }

  // Silent Now Playing preview. Time is derived from a clock, never frame count.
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
      'Ultraviolet',
      'Mesa Radio',
      242,
      [
        'Windows open to the night',
        'Violet on the avenue',
        'All our little satellites',
        'Turn their lights to you',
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
    const line = lines[Math.floor(position / 5) % lines.length];
    if ($('#lyrics').textContent !== line) {
      text('#lyrics', line);
      animate(
        $('#lyrics'),
        [
          { opacity: 0, transform: 'translateY(5px)' },
          { opacity: 1, transform: 'none' },
        ],
        270,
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
    else if (open && island.dataset.tab === 'agents' && listVisible) timer = setInterval(elapsed, 1000);
  }
  function updatePlayer() {
    const music = island.dataset.tab === 'music';
    island.dataset.track = trackIndex;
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
      open && !island.hidden ? t('Try the notch', '试试灵动岛') : t('Expand notch', '展开灵动岛'),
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

  let files, cleared;
  const snippets = [
    ['Safari', 1, 'github.com/pixelpsyche/island4mac'],
    ['Terminal', 3, 'swift build -c release'],
    ['Notes', 8, 'Review the new music controls'],
  ];
  function clipboard() {
    const cards = $('#clipboard .cards');
    text('#paste', pasted ? t('✓ Pasted into Terminal', '✓ 已粘贴至终端') : t('Click to paste', '点按粘贴'));
    $('#clearClips').textContent = cleared ? t('Restore samples', '恢复示例') : t('Clear', '清空');
    if (cleared) {
      cards.innerHTML = `<span class="empty">${t('Clipboard empty', '剪贴板为空')}</span>`;
      text('#paste', '');
      return;
    }
    cards.innerHTML = snippets
      .map(([app, age, snippet], index) => {
        const name = t(app, ['Safari', '终端', '备忘录'][index]);
        const value = zh && index === 2 ? '检查新的音乐控制功能' : snippet;
        return `<button class="card"><strong><i>${['↗', '❯', '≡'][index]}</i>${name}</strong><small>${age}${t('m ago', ' 分钟前')}</small><span>${value}</span></button>`;
      })
      .join('');
    all('#clipboard .card').forEach((button) => {
      button.onclick = () => {
        pasted = button.querySelector('span').textContent;
        terminal();
        text('#paste', t('✓ Pasted into Terminal', '✓ 已粘贴至终端'));
        animate($('#command'), [{ opacity: 0.2 }, { opacity: 1 }], 230);
      };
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
    if (!files.length)
      cards.innerHTML = `<span class="empty">${t('Drop files here', '将文件拖到这里')}</span>`;
    files.forEach((name, index) => {
      const card = document.createElement('div');
      card.className = 'card';
      card.innerHTML = icon(name === 'Design' ? 'folder' : 'clip') + `<b></b><button>${icon('x')}</button>`;
      card.querySelector('b').textContent = name;
      card.title = name;
      const remove = card.querySelector('button');
      remove.setAttribute('aria-label', t('Remove ', '移除 ') + name);
      remove.onclick = () => {
        files.splice(index, 1);
        shelf();
        (cards.children[index]?.querySelector('button') || $('#add')).focus({ preventScroll: true });
      };
      cards.append(card);
    });
  }
  function addFiles(names) {
    files = [...new Set([...names, ...files])];
    showTab('files');
    shelf();
    $('#files .cards').scrollLeft = 0;
    animate(
      $('#files .card'),
      [{ transform: 'scale(.86)' }, { transform: 'scale(1.04)' }, { transform: 'none' }],
      290,
    );
  }
  let sampleIndex;
  $('#add').onclick = () => addFiles([`Sketch-${++sampleIndex}.png`]);
  $('#clearFiles').onclick = () => {
    files = [];
    shelf();
  };
  all('.sample').forEach((sample) => {
    sample.onclick = () => addFiles([sample.textContent]);
    sample.ondragstart = (event) => event.dataTransfer.setData('text/plain', sample.textContent);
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
    // File contents never leave the visitor's device. Only render names.
    const names = [...event.dataTransfer.files].map((file) => file.name);
    const sample = event.dataTransfer.getData('text/plain');
    if (names.length) addFiles(names);
    else if (sample) addFiles([sample]);
  };

  // Settings preview is local to the page, independent of the four demo tabs.
  const plugins = [
    ['Agents', 'terminal', '智能体'],
    ['Music', 'note', '音乐'],
    ['Clipboard', 'clip', '剪贴板'],
    ['Files', 'folder', '文件'],
    ['Battery', 'battery', '电池', 'Mac and Bluetooth batteries', 'Mac 和蓝牙设备电量'],
    ['Timer', 'clock', '计时器', 'Countdown presets', '倒计时预设'],
    ['System', 'activity', '系统', 'CPU, memory and network', 'CPU、内存与网络'],
    ['Storage', 'box', '存储', 'Inspect System Data', '查看系统数据'],
    ['Notes', 'clip', '便笺', 'Text, links and files', '文字、链接和文件'],
    ['Wi-Fi Helper', 'wifi', 'Wi-Fi 助手', 'Find captive portals', '检测网络登录页'],
    ['GitHub Status', 'github', 'GitHub 状态', 'GitHub service health', 'GitHub 服务运行状况'],
    ['Clash', 'globe', 'Clash', 'Modes, rules and nodes', '模式、规则和节点'],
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
    plugins.forEach(([en, symbol, cn, description, summary], index) => {
      const added = installed.has(index);
      if (!added && !(en + cn).toLowerCase().includes(query)) return;
      const name = t(en, cn);
      const item = document.createElement('div');
      item.className = 'module';
      const status = installed.get(index) ? t('Enabled', '已启用') : t('Disabled', '已停用');
      const detail = added ? (index < 4 ? t('Bundled · ', '内置 · ') : '') + status : t(description, summary);
      item.innerHTML = `${icon(symbol)}<span>${name}<small>${detail}</small></span><button></button>`;
      const button = item.querySelector('button');
      button.id = 'module-' + index;
      if (added) {
        button.setAttribute('role', 'switch');
        button.setAttribute('aria-label', name);
        button.setAttribute('aria-checked', installed.get(index));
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
      text('#copied', t('Copied', '已复制'));
    } catch {
      const range = document.createRange();
      range.selectNodeContents(code);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
      text('#copied', t('Select Copy to copy the highlighted command.', '请复制选中的命令。'));
    }
    copyTimer = setTimeout(() => text('#copied', ''), 2600);
  };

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
    animate($('.pitch'), [{ opacity: 0.55 }, { opacity: 1 }], 200);
  }
  $('#language').onclick = () => {
    language(!zh);
    try {
      localStorage.setItem('island4mac.language', document.documentElement.lang);
    } catch {}
  };
  function reset() {
    answer = pasted = '';
    listVisible = cleared = playing = musicSeen = false;
    started = Date.now();
    activeSession = trackIndex = sampleIndex = 0;
    position = 42;
    lastTick = null;
    files = ['Mockup.png', 'IslandKit.swift'];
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
