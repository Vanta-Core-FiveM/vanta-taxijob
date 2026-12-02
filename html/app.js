// vanta-taxijob page: the taxi meter (numbers sent by the server) and the list menus.
(() => {
    const $ = (s) => document.querySelector(s);
    const esc = (t) => String(t ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const IN_GAME = typeof window.GetParentResourceName === 'function';
    const post = (event, data) =>
        IN_GAME
            ? fetch(`https://${GetParentResourceName()}/${event}`, { method: 'POST', body: JSON.stringify(data || {}) }).catch(() => {})
            : console.log('[preview]', event, data);
    const num = (n) => (Number.isFinite(Number(n)) ? Number(n) : 0);
    const money = (n) => '$' + num(n).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

    // ── meter ──
    const meterState = { show: false, running: false, fare: 0, miles: 0, perMile: 0 };
    function meter(d) {
        Object.assign(meterState, d);
        const el = $('#meter');
        el.classList.toggle('is-hidden', !meterState.show);
        if (!meterState.show) return;
        el.innerHTML = `
            <div class="v-panel taxi-meter__card">
                <div class="taxi-meter__head">
                    <span class="taxi-meter__title">Taxi meter</span>
                    <span class="taxi-meter__state ${meterState.running ? 'is-on' : ''}">${meterState.running ? 'Running' : 'Stopped'}</span>
                </div>
                <div class="taxi-meter__fare">${esc(money(meterState.fare))}</div>
                <div class="taxi-meter__row">
                    <div class="taxi-meter__cell"><strong>${esc(money(meterState.perMile))}</strong><small>Per mile</small></div>
                    <div class="taxi-meter__cell"><strong>${esc(num(meterState.miles).toFixed(2))} mi</strong><small>Distance</small></div>
                </div>
            </div>`;
    }

    // ── list menu ──
    function menu(d) {
        const el = $('#menu');
        el.classList.toggle('is-hidden', !d.show);
        if (!d.show) return;
        const items = d.items || [];
        el.innerHTML = `
            <div class="v-panel taxi-menu__card">
                <header class="taxi-menu__head"><h3>${esc(d.title)}</h3><button type="button" class="taxi-menu__close" data-close title="Close">&times;</button></header>
                <div class="taxi-menu__list">
                    ${items.map((item, i) => `
                        <button type="button" class="taxi-menu__item" data-index="${i + 1}">
                            <strong>${esc(item.label)}</strong>${item.sub ? `<small>${esc(item.sub)}</small>` : ''}
                        </button>`).join('') || '<p class="taxi-menu__empty">Nothing here</p>'}
                </div>
            </div>`;
    }

    $('#menu').addEventListener('click', (e) => {
        if (e.target.closest('[data-close]')) return post('menuClose');
        const item = e.target.closest('[data-index]');
        if (item) post('menuSelect', { index: Number(item.dataset.index) });
    });
    window.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && !$('#menu').classList.contains('is-hidden')) post('menuClose');
    });

    const handlers = { meter, menu };
    window.addEventListener('message', (e) => {
        const d = e.data || {};
        if (handlers[d.action]) handlers[d.action](d.data || {});
    });

    // Outside the game: sample screens to check the layout (?meter, ?menu)
    if (!IN_GAME) {
        document.body.style.background = 'linear-gradient(180deg, #4b5563, #1f2937)';
        const q = location.search.slice(1) || 'meter';
        meter({ show: true, running: true, fare: 142.5, miles: 1.14, perMile: 125 });
        if (q === 'menu') menu({ show: true, title: 'Taxi', items: [{ label: 'Find a fare', sub: 'Dispatch sends you an NPC passenger' }, { label: 'Start the meter', sub: 'For a player passenger' }, { label: '<b>escaped</b>' }] });
    }

    // Accent colour from vanta-core
    if (IN_GAME) {
        fetch(`https://${GetParentResourceName()}/vantaAccent`, { method: 'POST', body: '{}' })
            .then((r) => r.json())
            .then((d) => {
                if (d && typeof d.accent === 'string' && /^#[0-9a-f]{3,8}$/i.test(d.accent)) {
                    document.documentElement.style.setProperty('--v-accent', d.accent);
                }
            })
            .catch(() => {});
    }
})();
