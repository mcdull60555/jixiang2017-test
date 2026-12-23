/* 基翔學習通（測試版）：冒險模式卡片。資料來自 game_state()，規則在 sql/phase_n_game.sql */
(function () {
    const GEAR = [[1, "shoes", "鞋子"], [2, "weapon", "武器"], [3, "top", "上衣"], [4, "pants", "下身"], [5, "hat", "帽子"], [6, "gloves", "手套"], [7, "cape", "披風"], [15, "face", "臉飾"]];
    const JOBS = [["sword", "劍士", "近戰物理坦克與輸出，血高防厚。"],
        ["support", "服事", "團隊核心治療與輔助，提供補血與增益狀態。"],
        ["mage", "魔法師", "遠程屬性魔法輸出，擅長大範圍法術轟炸，群體刷怪效率極快。"],
        ["thief", "盜賊", "高攻速、高迴避的近戰刺客型角色，主打單體連擊與暴擊爆發。"],
        ["archer", "弓箭手", "遠程物理輸出，射程遠、攻速快。"]];
    const art = (n, cls) => `<img src="assets/game/${n}.png?v=3" alt="" class="${cls}">`;
    const MONSTERS = ["小青龍", "獨眼泡泡", "紅帽菇菇", "藍海章魚", "青苔石巨人", "火尾狐", "企鵝王", "魔法幽靈",
        "紅蟹騎士", "河豚球球", "珊瑚海龜", "圍巾雪人", "小白熊", "雪鴞博士", "紫翼蝙蝠", "南瓜怪"];
    // 主題：[名稱, 集滿稱號, 怪物編號]。打王順序照這裡排，一個主題約打 4 週
    const THEMES = [
        ["🌲 森林冒險", "森林守護者", [2, 4, 5, 0]],
        ["🌊 海洋祕境", "海洋探險家", [3, 8, 9, 10]],
        ["❄️ 冰雪王國", "冰雪勇士", [6, 11, 12, 13]],
        ["🌙 暗夜城堡", "暗夜獵人", [1, 14, 15, 7]]
    ];
    const ORDER = THEMES.flatMap(t => t[2]);
    const PRIZES = [[3, "prize-star", "見習勇者", "星星徽章"], [6, "prize-mask", "怪物獵人", "神祕面具"], [10, "prize-cape", "傳說英雄", "黃金披風"]];
    const NEED = 20, WEEK_MAX = 10;   // 20 片開一隻；碎片按那週完成率給，全部完成 10 片
    const shardsOf = c => c && c.shards != null ? c.shards : c && c.total ? Math.round(WEEK_MAX * c.done / c.total) : 0;
    const MULTS = [[15, 1.3], [10, 1.2], [5, 1.1]];   // 要跟 sql/phase_s_balance.sql 的 game_mult 一致
    const monsterOf = week => ORDER[Math.floor(Date.parse(week) / 6048e5) % ORDER.length];
    let lastKey = "", lastAt = 0, busy = false, openSid = null, asked = null;   // openSid＝目前打開角色視窗的學生

    // 角色內容放在彈出視窗，點學生端頭像才打開
    function showPanel(box) {
        const on = !!openSid && openSid === loggedInStudentId;
        box.classList.toggle("hidden", !on);
        document.body.style.overflow = on ? "hidden" : "";
    }
    function setAvatar(box, d) {
        const av = document.getElementById("studentAvatarContainer");
        if (!av) return;
        let tag = document.getElementById("gameAvatarTag");
        if (!d) { av.onclick = null; av.style.cursor = ""; if (tag) tag.remove(); openSid = null; showPanel(box); return; }
        if (!tag) {
            tag = document.createElement("div");
            tag.id = "gameAvatarTag";
            tag.className = "absolute -bottom-2 left-1/2 -translate-x-1/2 whitespace-nowrap bg-amber-400 text-slate-900 text-[10px] font-black rounded-full px-1.5 shadow cursor-pointer";
            av.parentElement.appendChild(tag);
        }
        tag.textContent = `${d.weeks.some(w => w.canClaim) ? "🎁" : "⚔️"} Lv.${d.level}`;
        av.style.cursor = "pointer";
        av.onclick = tag.onclick = () => { openSid = loggedInStudentId; showPanel(box); window.renderGameCard_(true); };
    }
    // 登出或換人時把視窗收掉
    setInterval(() => {
        const box = document.getElementById("gameCard");
        if (box && openSid && openSid !== loggedInStudentId) { openSid = null; showPanel(box); }
    }, 1000);

    window.renderGameCard_ = async function (force) {
        const box = document.getElementById("gameCard");
        const sid = loggedInStudentId;
        if (!box || !sid || busy) return;
        const cls = currentViewClass_() || (window.appData.tasks.find(t => t.studentId === sid) || {}).classId;
        if (!cls) { setAvatar(box, null); return; }
        const key = sid + cls + window.appData.tasks.filter(t => t.studentId === sid).map(t => t.id + t.teacherStatus + t.studentChecked).join();
        if (!force && key === lastKey && Date.now() - lastAt < 60000) return;
        busy = true;
        const { data, error } = await sb.rpc("game_state", { p_student_id: sid, p_class: cls });
        busy = false;
        if (sid !== loggedInStudentId) return;
        if (error) { setAvatar(box, null); console.warn("game_state", error.message); return; }
        lastKey = key; lastAt = Date.now();
        draw(box, cls, data);
    };

    function draw(box, cls, d) {
        const into = Math.round(d.xpInto / d.xpNeed * 100), locked = d.overdue.length > 0;
        const gear = GEAR.map(([lv, key, name]) =>
            `<div class="text-center rounded-lg border border-slate-100 bg-amber-50/40 p-1 ${d.level >= lv ? "" : "opacity-30 grayscale"}">${art("gear-" + key, "h-9 w-full object-contain")}<div class="text-[10px] text-slate-500">${d.level >= lv ? name : "Lv." + lv}</div></div>`).join("");
        if (!JOBS.some(j => j[0] === d.job)) d.job = null;
        const jobName = (JOBS.find(j => j[0] === d.job) || [0, "見習生"])[1];
        const look = d.look || "boy", mine = !isTeacherLoggedIn;
        // 碎片依寶箱先後累加，滿 NEED 片開出當週的王；已經有了就開下一隻
        const got = {}; let shards = 0, open = 0;
        const themeOf = i => THEMES.findIndex(t => t[2].includes(i));
        const seen = new Set();   // 只公開打過王的主題，之後的主題不預告
        (d.cards || []).forEach(c => {
            shards += shardsOf(c);
            const boss = monsterOf(c.week);
            seen.add(themeOf(boss));
            while (shards >= NEED && open < MONSTERS.length) {
                const i = [boss, ...THEMES[themeOf(boss)][2], ...[...seen].flatMap(t => THEMES[t][2])].find(x => !got[x]);
                if (i === undefined) break;   // 已出現的主題都收齊了，碎片先存著
                got[i] = true; open++; shards -= NEED;
            }
        });
        const full = open >= MONSTERS.length;
        const shardBar = full ? `<p class="text-[11px] text-emerald-600 font-bold mb-1">圖鑑全部收集完成！</p>` : `
            <div class="h-2 bg-slate-100 rounded-full overflow-hidden"><div class="h-full bg-amber-500" style="width:${Math.min(shards / NEED, 1) * 100}%"></div></div>
            <p class="text-[10px] text-slate-500 mt-1 mb-1">碎片 ${shards}/${NEED}　打倒王按自己完成率給，沒打倒按貢獻給</p>`;
        const title = PRIZES.filter(p => d.trophies >= p[0]).pop();
        const book = `<div><p class="text-[11px] font-bold text-slate-600 mb-1">怪物圖鑑　已收集 ${open} 隻</p>${shardBar}
            ${THEMES.map(([name, title, ids], t) => {
                const n = ids.filter(i => got[i]).length;
                const now = ids.includes(monsterOf((d.weeks || [])[0]?.weekStart || Date.now()));
                if (!now && !seen.has(t)) return "";
                return `<details class="rounded-lg border ${n === ids.length ? "border-amber-400 bg-amber-50" : "border-slate-200"} p-1.5 mb-1"${now ? " open" : ""}>
                    <summary class="text-[11px] font-bold text-slate-600 cursor-pointer">${name}　${n}/${ids.length}${n === ids.length ? `　🏅${title}` : ""}</summary>
                    <div class="grid grid-cols-4 gap-1 mt-1">${ids.map(i => `<div class="rounded-lg border border-slate-100 p-1 text-center">${art("mon-" + i, "h-10 mx-auto object-contain" + (got[i] ? "" : " brightness-0 opacity-20"))}<div class="text-[10px] text-slate-500">${got[i] ? MONSTERS[i] : "？？？"}</div></div>`).join("")}</div></details>`;
            }).join("")}</div>
            <div><p class="text-[11px] font-bold text-slate-600 mb-1">寶箱累積獎勵</p>
            <div class="grid grid-cols-3 gap-1">${PRIZES.map(([need, img, t, item]) => `<div class="rounded-lg border p-1 text-center ${d.trophies >= need ? "border-amber-400 bg-amber-50" : "border-slate-100 opacity-40 grayscale"}">${art(img, "h-8 mx-auto object-contain")}<div class="text-[10px] font-bold text-slate-600">${item}</div><div class="text-[10px] text-slate-500">${d.trophies >= need ? "稱號：" + t : need + " 個寶箱"}</div></div>`).join("")}</div></div>`;
        let pick = "";
        if (!d.job) {
            const can = mine && d.level >= 10;
            pick = `<div><p class="text-[11px] font-bold text-slate-600 mb-1">${d.level >= 10 ? "可以一轉了！選一個職業（選了不能改）" : "Lv.10 一轉"}</p>
                <div class="space-y-1">${JOBS.map(([k, n, about]) => `<button type="button" data-job="${k}" data-name="${n}" ${can ? "" : "disabled"} class="gameJob w-full flex items-center gap-2 text-left rounded-lg border p-1.5 ${can ? "border-amber-400 bg-amber-50" : "border-slate-100 " + (d.level >= 10 ? "" : "opacity-60 grayscale")}">${art(`job-${k}-${look}`, "h-14 w-14 shrink-0 object-contain")}<span class="min-w-0"><span class="block text-xs font-bold text-slate-700">${n}</span><span class="block text-[10px] text-slate-500">${about}</span></span></button>`).join("")}</div></div>`;
        }
        const hero = `<div class="rounded-xl bg-gradient-to-b from-sky-100 to-lime-100 p-3 text-center">
            ${art(d.job ? `job-${d.job}-${look}` : "novice-" + look, "h-28 mx-auto object-contain")}
            ${title ? `<p class="text-xs font-bold text-slate-700 mt-1">【${title[2]}】</p>` : ""}
            ${!d.job && mine ? `<div class="flex justify-center gap-2 mt-1">${[["boy", "男生"], ["girl", "女生"]].map(([k, n]) => `<button type="button" data-look="${k}" class="gameLook text-[11px] px-3 py-1 rounded-full ${look === k ? "bg-indigo-600 text-white" : "bg-white text-slate-600"}">${n}</button>`).join("")}</div>` : ""}</div>`;
        const weeks = d.weeks.map((w, i) => {
            if (i === 1 && !(w.open && w.hp)) return "";
            if (!w.hp) return `<p class="text-xs text-slate-500">本週的王還沒出現（老師還沒派發項目）</p>`;
            const left = Math.max(w.hp - w.damage, 0), boss = monsterOf(w.weekStart);
            let foot;
            if (w.claimed) foot = `<span class="text-emerald-600 font-bold">✅ 已領取 ${shardsOf((d.cards || []).find(c => c.week === w.weekStart))} 片碎片</span>`;
            else if (w.canClaim && !w.win) foot = `<button type="button" data-week="${w.weekStart}" class="gameClaim bg-amber-500 text-white font-bold px-4 py-2 rounded-lg">🎁 領取寶箱</button>`;
            else if (w.canClaim) foot = `<button type="button" data-week="${w.weekStart}" class="gameClaim bg-amber-500 text-white font-bold px-4 py-2 rounded-lg">🎁 領取寶箱</button>`;
            else if (locked) foot = `<span class="text-rose-600 font-bold">🔒 寶箱鎖住了：先把拖欠的項目補完</span>`;
            else if (!w.mine) foot = `<span class="text-slate-500">至少完成 1 項，才能分寶箱</span>`;
            else if (left) foot = `<span class="text-slate-500">沒打倒也有寶箱，下週一、二領</span>`;
            else foot = `<span class="text-slate-500">王倒下了！週五開放領寶箱</span>`;
            return `<div class="border border-slate-200 rounded-xl p-3 space-y-2">
                <div class="flex justify-between text-xs font-bold text-slate-700"><span>${i ? "上週" : "本週"}全班打王：${MONSTERS[boss]}</span><span>${!left ? "已打倒" : left > 70 ? "精神飽滿" : left > 30 ? "受傷了" : "快倒了！"}</span></div>
                ${art("mon-" + boss, "h-16 mx-auto object-contain" + (left ? "" : " grayscale opacity-50"))}
                <div class="h-2.5 bg-slate-100 rounded-full overflow-hidden"><div class="h-full bg-rose-500" style="width:${left / w.hp * 100}%"></div></div>
                <div class="flex justify-between items-center gap-2 text-xs"><span class="text-slate-500">你的貢獻 ${w.share}%</span>${foot}</div></div>`;
        }).join("");
        const list = locked ? `<div class="bg-rose-50 border border-rose-200 rounded-xl p-3 text-xs text-rose-700"><p class="font-bold">拖欠中 ${d.overdue.length} 項</p>${d.overdue.slice(0, 5).map(t =>
            `<p>・${escHtml_(t.date.slice(5))} ${escHtml_(t.subject)} ${escHtml_(t.title)}${t.status === "待訂正" ? "（待訂正）" : ""}</p>`).join("")}${d.overdue.length > 5 ? "<p>…</p>" : ""}</div>` : "";
        if (box.parentElement !== document.body) document.body.appendChild(box);
        box.className = "fixed inset-0 z-[9000] bg-slate-900/60 overflow-y-auto p-3";
        box.innerHTML = `<div class="bg-white rounded-xl p-3 sm:p-4 shadow-xl space-y-3 max-w-md mx-auto">
            <div class="flex justify-between items-center gap-2"><h3 class="font-bold text-slate-800 text-sm sm:text-base">⚔️ ${jobName} Lv.${d.level}</h3><span class="ml-auto text-xs font-bold text-amber-600">🎁 寶箱 ${d.trophies}</span><button type="button" class="gameClose w-8 h-8 rounded-full bg-slate-100 text-slate-600 font-bold">✕</button></div>
            ${hero}
            <div><div class="h-2 bg-slate-100 rounded-full overflow-hidden"><div class="h-full bg-indigo-500" style="width:${into}%"></div></div><p class="text-[10px] text-slate-500 mt-1">再 ${d.xpNeed - d.xpInto} 經驗值升級</p></div>
            <div class="rounded-lg bg-amber-50 border border-amber-200 px-2 py-1.5 text-[11px] text-amber-700">${(() => {
                const now = (MULTS.find(m => d.level >= m[0]) || [1, 1])[1], next = [...MULTS].reverse().find(m => d.level < m[0]);
                return `🎟️ 寶箱點數加乘 <b>×${now}</b>${next ? `（Lv.${next[0]} 變 ×${next[1]}）` : "（最高）"}<br>上週 KPI 100% 並開寶箱，500 點才會加乘`;
            })()}</div>
            <div class="grid grid-cols-4 gap-1">${gear}</div>${pick}${list}${weeks}${book}</div>`;
        setAvatar(box, d);
        showPanel(box);
        const close = () => { openSid = null; showPanel(box); };
        const first = mine && !d.look && !d.job;   // 第一次進來：先選角色
        if (first) box.firstElementChild.innerHTML = `
            <div class="flex justify-between items-center"><h3 class="font-bold text-slate-800 text-base">選擇你的角色</h3><button type="button" class="gameClose w-8 h-8 rounded-full bg-slate-100 text-slate-600 font-bold">✕</button></div>
            <div class="grid grid-cols-2 gap-3">${[["boy", "男生"], ["girl", "女生"]].map(([k, n]) => `<button type="button" data-look="${k}" class="gameLook rounded-xl border-2 border-slate-200 bg-gradient-to-b from-sky-100 to-lime-100 p-3 hover:border-indigo-500">${art("novice-" + k, "h-40 mx-auto object-contain")}<span class="block mt-2 font-bold text-slate-700">${n}</span></button>`).join("")}</div>
            <p class="text-[11px] text-slate-500 text-center">Lv.10 轉職前都可以更換</p>`;
        if (first && asked !== loggedInStudentId) { asked = openSid = loggedInStudentId; showPanel(box); }
        box.querySelector(".gameClose").onclick = close;
        box.onclick = ev => { if (ev.target === box) close(); };
        const setHero = async (look, job) => {
            const { error } = await sb.rpc("game_set_hero", { p_class: cls, p_look: look, p_job: job });
            if (error) alert("儲存失敗：" + error.message);
            window.renderGameCard_(true);
        };
        box.querySelectorAll(".gameLook").forEach(b => b.onclick = () => setHero(b.dataset.look, null));
        box.querySelectorAll(".gameJob").forEach(b => b.onclick = () => {
            if (confirm(`確定轉職成「${b.dataset.name}」？選了就不能改喔`)) setHero(null, b.dataset.job);
        });
        box.querySelectorAll(".gameClaim").forEach(b => b.onclick = async () => {
            b.disabled = true;
            const { error } = await sb.rpc("game_claim", { p_class: cls, p_week: b.dataset.week });
            if (error) alert("領取失敗：" + error.message);
            window.renderGameCard_(true);
        });
    }

    /* 老師端：上週 KPI 發點名單 */
    let pBusy = false, pAt = 0;
    window.renderPointsCard_ = async function () {
        const box = document.getElementById("pointsCard");
        if (!box || !isTeacherLoggedIn || pBusy || Date.now() - pAt < 3000) return;
        pBusy = true;
        const { data, error } = await sb.rpc("game_points_list");
        pBusy = false; pAt = Date.now();
        if (error) { box.classList.add("hidden"); console.warn("game_points_list", error.message); return; }
        drawPoints(box, data);
    };

    let pOpen = false;   // 還有人沒發就攤開；發完收起，之後手動打開會記住
    function drawPoints(box, d) {
        const can = d.list.filter(r => r.base), rest = d.list.filter(r => !r.base);
        const todo = can.filter(r => !r.given);
        if (todo.length) pOpen = false;
        const rows = can.map(r => `
            <div class="flex items-center gap-2 border-t border-slate-100 py-1 text-xs">
                <span class="flex-1 min-w-0 truncate font-bold ${r.given ? "text-slate-400" : "text-slate-800"}">${["🥇", "🥈", "🥉"][r.rank - 1] || ""}${escHtml_(r.name)}${r.claimed ? " 🎁" : ""}</span>
                <span class="shrink-0 ${r.given ? "text-slate-400" : "text-emerald-700"}">${r.base}${r.mult > 1 ? `<span class="text-amber-600">(×${r.mult})</span>` : ""}${r.bonus ? ` ＋組${r.bonus}` : ""}</span>
                <button type="button" data-id="${escHtml_(r.id)}" data-given="${r.given ? 1 : ""}" class="givePts shrink-0 w-14 py-1 rounded-md font-bold ${r.given ? "bg-slate-100 text-slate-500" : "bg-indigo-600 text-white"}">${r.given ? "✓已發" : "發放"}</button>
            </div>`).join("");
        const others = rest.length ? `<details class="border-t border-slate-100 pt-1"><summary class="text-[11px] text-slate-500 cursor-pointer">不發點 ${rest.length} 人</summary><div class="grid gap-x-6 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">
            ${rest.map(r => `<p class="text-[11px] text-slate-500 py-0.5">${escHtml_(r.name)}${r.claimed ? " 🎁" : ""}　${r.done}/${r.total}${r.oldOverdue ? `<span class="text-rose-600">　舊欠 ${r.oldOverdue} 項</span>` : ""}</p>`).join("")}</div></details>` : "";
        box.classList.remove("hidden");
        box.innerHTML = `<details${todo.length || pOpen ? " open" : ""}><summary class="cursor-pointer font-bold text-slate-800 text-sm">🎟️ 上週發點（${escHtml_(d.weekStart.slice(5))} 起）
                <span class="font-normal text-xs ${todo.length ? "text-indigo-600" : "text-slate-500"}">${todo.length ? `待發 ${todo.length} 人` : can.length ? "✓ 已全數發放" : "無人可發"}</span></summary>
            <div class="mt-1"><div class="grid gap-x-6 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">${rows}</div>${others}${d.list.length ? `<p class="text-[10px] text-slate-400 pt-1">🎁＝已開寶箱　組＝分組點數</p>` : `<p class="text-xs text-slate-500">上週沒有派發項目</p>`}</div></details>`;
        box.querySelector("details").addEventListener("toggle", ev => { if (!todo.length) pOpen = ev.target.open; });
        if (todo.length) box.querySelector("summary").onclick = ev => ev.preventDefault();   // 待發放時不能收起
        box.querySelectorAll(".givePts").forEach(b => b.onclick = async () => {
            b.disabled = true;
            const { data, error } = await sb.rpc("game_points_give", { p_student_id: b.dataset.id, p_week: d.weekStart, p_given: !b.dataset.given });
            if (error) { alert("儲存失敗：" + error.message); b.disabled = false; return; }
            drawPoints(box, data);
        });
    }
})();
