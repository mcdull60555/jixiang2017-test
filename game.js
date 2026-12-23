/* 基翔學習通（測試版）：冒險模式卡片。資料來自 game_state()，規則在 sql/phase_n_game.sql */
(function () {
    const GEAR = [[1, "🥾", "新手靴"], [2, "🗡️", "木劍"], [3, "🛡️", "盾牌"], [5, "🧢", "冒險帽"], [7, "🏹", "長弓"], [10, "🧥", "披風"], [15, "👑", "王者之冠"]];
    const BOSS = ["🐲", "👾", "🦖", "🐙", "👹"];
    let lastKey = "", lastAt = 0, busy = false;

    window.renderGameCard_ = async function (force) {
        const box = document.getElementById("gameCard");
        const sid = loggedInStudentId;
        if (!box || !sid || busy) return;
        const cls = currentViewClass_() || (window.appData.tasks.find(t => t.studentId === sid) || {}).classId;
        if (!cls) { box.classList.add("hidden"); return; }
        const key = sid + cls + window.appData.tasks.filter(t => t.studentId === sid).map(t => t.id + t.teacherStatus + t.studentChecked).join();
        if (!force && key === lastKey && Date.now() - lastAt < 60000) return;
        busy = true;
        const { data, error } = await sb.rpc("game_state", { p_student_id: sid, p_class: cls });
        busy = false;
        if (sid !== loggedInStudentId) return;
        if (error) { box.classList.add("hidden"); console.warn("game_state", error.message); return; }
        lastKey = key; lastAt = Date.now();
        draw(box, cls, data);
    };

    function draw(box, cls, d) {
        const into = d.xp % 100, locked = d.overdue.length > 0;
        const gear = GEAR.map(([lv, icon, name]) =>
            `<div class="text-center w-12 ${d.level >= lv ? "" : "opacity-30 grayscale"}" title="${name}"><div class="text-2xl">${icon}</div><div class="text-[10px] text-slate-500">${d.level >= lv ? name : "Lv." + lv}</div></div>`).join("");
        const weeks = d.weeks.map((w, i) => {
            if (i === 1 && !(w.open && w.hp)) return "";
            if (!w.hp) return `<p class="text-xs text-slate-500">本週的王還沒出現（老師還沒派發項目）</p>`;
            const left = Math.max(w.hp - w.damage, 0), boss = BOSS[Math.floor(Date.parse(w.weekStart) / 6048e5) % BOSS.length];
            let foot;
            if (w.claimed) foot = `<span class="text-emerald-600 font-bold">✅ 寶箱已領取</span>`;
            else if (w.canClaim) foot = `<button type="button" data-week="${w.weekStart}" class="gameClaim bg-amber-500 text-white font-bold px-4 py-2 rounded-lg">🎁 領取寶箱</button>`;
            else if (locked) foot = `<span class="text-rose-600 font-bold">🔒 寶箱鎖住了：先把拖欠的項目補完</span>`;
            else if (!w.mine) foot = `<span class="text-slate-500">至少完成 1 項，才能分寶箱</span>`;
            else if (left) foot = `<span class="text-slate-500">打倒後，週五到下週三可以領寶箱</span>`;
            else foot = `<span class="text-slate-500">王倒下了！週五開放領寶箱</span>`;
            return `<div class="border border-slate-200 rounded-xl p-3 space-y-2">
                <div class="flex justify-between text-xs font-bold text-slate-700"><span>${i ? "上週" : "本週"}全班打王 ${left ? boss : "💥"}</span><span>${left ? `血量 ${left}/${w.hp}` : "已打倒"}</span></div>
                <div class="h-2.5 bg-slate-100 rounded-full overflow-hidden"><div class="h-full bg-rose-500" style="width:${left / w.hp * 100}%"></div></div>
                <div class="flex justify-between items-center gap-2 text-xs"><span class="text-slate-500">你打了 ${w.mine} 下</span>${foot}</div></div>`;
        }).join("");
        const list = locked ? `<div class="bg-rose-50 border border-rose-200 rounded-xl p-3 text-xs text-rose-700"><p class="font-bold">拖欠中 ${d.overdue.length} 項</p>${d.overdue.slice(0, 5).map(t =>
            `<p>・${escHtml_(t.date.slice(5))} ${escHtml_(t.subject)} ${escHtml_(t.title)}${t.status === "待訂正" ? "（待訂正）" : ""}</p>`).join("")}${d.overdue.length > 5 ? "<p>…</p>" : ""}</div>` : "";
        box.classList.remove("hidden");
        box.innerHTML = `
            <div class="flex justify-between items-center"><h3 class="font-bold text-slate-800 text-sm sm:text-base">⚔️ 冒險模式 Lv.${d.level}</h3><span class="text-xs font-bold text-amber-600">🎁 寶箱 ${d.trophies}</span></div>
            <div><div class="h-2 bg-slate-100 rounded-full overflow-hidden"><div class="h-full bg-indigo-500" style="width:${into}%"></div></div><p class="text-[10px] text-slate-500 mt-1">再 ${100 - into} 經驗值升級</p></div>
            <div class="flex flex-wrap gap-1">${gear}</div>${list}${weeks}`;
        box.querySelectorAll(".gameClaim").forEach(b => b.onclick = async () => {
            b.disabled = true;
            const { error } = await sb.rpc("game_claim", { p_class: cls, p_week: b.dataset.week });
            if (error) alert("領取失敗：" + error.message);
            window.renderGameCard_(true);
        });
    }
})();
