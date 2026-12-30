import { C as e, S as t, w as n, x as r, y as i } from "./scene-D61v-KqP.js";
import { w as a } from "./styles-eMZVV-GM.js";
// src/capture/snapshot.ts
var o = /* @__PURE__ */ new WeakSet(), s = 65536;
function c(e) {
	let t = e.transferToImageBitmap();
	return o.add(t), e.width * e.height > s && (e.width = 0, e.height = 0), t;
}
function l(e) {
	return o.has(e);
}
// src/capture/bitmaps.ts
var u = 8388608, d = 512, f = class {
	onReady;
	byKey = /* @__PURE__ */ new Map();
	imagesBySrc = /* @__PURE__ */ new Map();
	idle = /* @__PURE__ */ new Set();
	idleDrawn = /* @__PURE__ */ new Set();
	drawn = /* @__PURE__ */ new WeakSet();
	idlePixels = 0;
	nextId = 1;
	uploads = /* @__PURE__ */ new Map();
	releases = [];
	sent = /* @__PURE__ */ new Set();
	disposed = !1;
	producing = 0;
	constructor(e) {
		this.onReady = e;
	}
	get(e) {
		let t = this.byKey.get(e);
		return t && this.wake(t), t;
	}
	findReadyImage(e, t, n, r) {
		let i = this.imagesBySrc.get(e);
		if (!i) return;
		let a = t * r, o = n * r, s, c = Infinity;
		for (let e of i) {
			if (e.state !== "ready" || e.width < t || e.height < n || e.width > a || e.height > o) continue;
			let r = e.width * e.height;
			r < c && (s = e, c = r);
		}
		return s && this.wake(s), s;
	}
	wake(e) {
		(this.idle.delete(e) || this.idleDrawn.delete(e)) && (this.idlePixels -= e.width * e.height);
	}
	create(e, t, n) {
		let r = {
			key: e,
			keep: n,
			bitmap: this.nextId++,
			state: "pending",
			width: 0,
			height: 0,
			refs: 0,
			waiting: /* @__PURE__ */ new Set(),
			owned: t,
			meta: null,
			generation: 0
		};
		return t || this.byKey.set(e, r), r;
	}
	putSync(e, t) {
		let n = this.create(e, !1, !0);
		return this.drawn.add(n), this.ready(n, t), n;
	}
	putAsync(e, t) {
		let n = this.create(e, !1, !0);
		return this.producing += 1, t().then((t) => {
			if (--this.producing, !t) return this.fail(n);
			this.disposed || this.byKey.get(e) !== n ? t.close() : (this.ready(n, t), this.onReady(n));
		}, () => {
			--this.producing, this.fail(n);
		}), n;
	}
	get busy() {
		return this.producing > 0;
	}
	owned(e) {
		return this.create(e, !0, !1);
	}
	replace(e, t) {
		if (this.disposed) {
			t.close();
			return;
		}
		let n = e.state === "ready", r = e.width !== t.width || e.height !== t.height;
		this.ready(e, t), r && n && (e.generation += 1), (!n || r) && this.onReady(e);
	}
	ready(e, t) {
		let n = this.idle.has(e) || this.idleDrawn.has(e);
		n && (this.idlePixels -= e.width * e.height), e.state = "ready", e.width = t.width, e.height = t.height, n && (this.idlePixels += e.width * e.height);
		let r = this.uploads.get(e.bitmap);
		if (r && r !== t && r.close(), this.uploads.set(e.bitmap, t), !e.owned && e.key.startsWith("img|")) {
			let t = e.key.indexOf("|", 4);
			if (t > 4) {
				let n = e.key.slice(t + 1), r = this.imagesBySrc.get(n);
				r || (r = /* @__PURE__ */ new Set(), this.imagesBySrc.set(n, r)), r.add(e);
			}
		}
		n && this.trim(u, d);
	}
	fail(e) {
		e.state = "failed", e.waiting.clear(), !this.disposed && e.refs && this.onReady(e);
	}
	acquire(e) {
		e.refs += 1, e.refs === 1 && this.wake(e);
	}
	release(e) {
		--e.refs, e.refs > 0 || e.owned || (e.refs = 0, e.state === "failed" ? this.byKey.delete(e.key) : e.keep ? ((this.drawn.has(e) ? this.idleDrawn : this.idle).add(e), this.idlePixels += e.width * e.height, this.trim(u, d)) : this.free(e));
	}
	trim(e, t) {
		if (!(this.idlePixels <= e && this.idle.size + this.idleDrawn.size <= t)) {
			for (let n of this.idleDrawn) {
				if (this.idlePixels <= e && this.idle.size + this.idleDrawn.size <= t) return;
				this.idleDrawn.delete(n), this.idlePixels -= n.width * n.height, this.free(n);
			}
			for (let n of this.idle) {
				if (this.idlePixels <= e && this.idle.size + this.idleDrawn.size <= t) return;
				this.idle.delete(n), this.idlePixels -= n.width * n.height, this.free(n);
			}
		}
	}
	drop(e) {
		this.free(e);
	}
	free(e) {
		if (this.byKey.get(e.key) === e && this.byKey.delete(e.key), !e.owned && e.key.startsWith("img|")) {
			let t = e.key.indexOf("|", 4);
			if (t > 4) {
				let n = e.key.slice(t + 1), r = this.imagesBySrc.get(n);
				r && (r.delete(e), r.size === 0 && this.imagesBySrc.delete(n));
			}
		}
		e.waiting.clear();
		let t = this.uploads.get(e.bitmap);
		t && (t.close(), this.uploads.delete(e.bitmap)), this.sent.delete(e.bitmap) && this.releases.push(e.bitmap), e.state = "failed";
	}
	hasPending() {
		return this.uploads.size > 0 || this.releases.length > 0;
	}
	take() {
		let e = [], t = [];
		for (let [n, r] of this.uploads) e.push({
			id: n,
			image: r,
			snapshot: l(r)
		}), t.push(r), this.sent.add(n);
		this.uploads.clear();
		let n = this.releases;
		return this.releases = [], {
			bitmaps: e,
			transfer: t,
			releases: n
		};
	}
	dispose() {
		this.disposed = !0;
		for (let e of this.uploads.values()) e.close();
		this.uploads.clear(), this.byKey.clear(), this.imagesBySrc.clear(), this.idle.clear(), this.idleDrawn.clear();
	}
}, p = [
	0,
	0,
	0,
	0
], m = [
	0,
	0,
	0,
	0
], h = [], g = [], _ = (e) => {
	if (e === "0px" || e === "") return 0;
	let t = Number.parseFloat(e);
	return Number.isFinite(t) ? t : 0;
};
function v(e, t) {
	let n = [], r = 0, i = "", a = 0;
	for (let o = 0; o < e.length; o += 1) {
		let s = e[o];
		if (i) s === i && (i = "");
		else if (s === "\"" || s === "'") i = s;
		else if (s === "(") r += 1;
		else if (s === ")") --r;
		else if (r === 0 && (t === " " ? s === " " || s === "\n" || s === "	" : s === t)) {
			let t = e.slice(a, o).trim();
			t && n.push(t), a = o + 1;
		}
	}
	let o = e.slice(a).trim();
	return o && n.push(o), n;
}
var y = /^(-?[\d.]+(?:e-?\d+)?)(px|%)?$/i;
function b(e, t) {
	if (e === "0px" || e === "0" || e === "0%") return 0;
	if (e === "100%") return t;
	if (e === "50%") return t * .5;
	let n = y.exec(e);
	if (!n) return null;
	let r = Number.parseFloat(n[1] ?? "");
	return Number.isFinite(r) ? n[2] === "%" ? r / 100 * t : r : null;
}
function x(e, t) {
	if (e === "0px" || e === "") return 0;
	let n = e.indexOf(" "), r = n < 0 ? e : e.slice(0, n);
	return Math.max(0, b(r, t) ?? _(r));
}
function S(e, t) {
	if (e === "0px" || e === "") return 0;
	let n = e.indexOf(" "), r = n < 0 ? e : e.slice(n + 1);
	return Math.max(0, b(r, t) ?? _(r));
}
function C(e, t, n, r) {
	let i = e.borderTopLeftRadius, a = e.borderTopRightRadius, o = e.borderBottomRightRadius, s = e.borderBottomLeftRadius;
	if (i === "0px" && a === "0px" && o === "0px" && s === "0px") return p;
	if (i === a && a === o && o === s) {
		let e = x(i, t), a = S(i, n), o = 1, s = e + e;
		s > t && s > 0 && (o = Math.min(o, t / s));
		let c = a + a;
		c > n && c > 0 && (o = Math.min(o, n / c));
		let l = Math.min(e, a) * o * r;
		return [
			l,
			l,
			l,
			l
		];
	}
	let c = x(i, t), l = S(i, n), u = x(a, t), d = S(a, n), f = x(o, t), m = S(o, n), h = x(s, t), g = S(s, n), _ = 1, v = c + u;
	v > t && v > 0 && (_ = Math.min(_, t / v));
	let y = h + f;
	y > t && y > 0 && (_ = Math.min(_, t / y));
	let b = l + g;
	b > n && b > 0 && (_ = Math.min(_, n / b));
	let C = d + m;
	C > n && C > 0 && (_ = Math.min(_, n / C));
	let w = _ * r;
	return [
		Math.min(c, l) * w,
		Math.min(u, d) * w,
		Math.min(f, m) * w,
		Math.min(h, g) * w
	];
}
function w(e, t, n, r, i) {
	return e === p || t === 0 && n === 0 && r === 0 && i === 0 ? e : [
		Math.max(0, e[0] - Math.max(t, i)),
		Math.max(0, e[1] - Math.max(t, n)),
		Math.max(0, e[2] - Math.max(r, n)),
		Math.max(0, e[3] - Math.max(r, i))
	];
}
function T(e, t, n, r, i) {
	return t === 0 && n === 0 && r === 0 && i === 0 && e.width >= 0 && e.height >= 0 ? e : {
		x: e.x + i,
		y: e.y + t,
		width: Math.max(0, e.width - i - n),
		height: Math.max(0, e.height - t - r)
	};
}
var E = /^-?[\d.]+(?:e-?\d+)?(px)?$/i, D = (e) => E.test(e), O = 512, k = /* @__PURE__ */ new Map(), A = /* @__PURE__ */ new Map();
function j(e, t) {
	if (e === "none" || e === "") return h;
	let r = k.get(e);
	if (r === void 0) {
		let t = [];
		for (let r of v(e, ",")) {
			let e = v(r, " ");
			if (e.includes("inset")) continue;
			let i = [], a = "";
			for (let t of e) D(t) ? i.push(_(t)) : a = a ? `${a} ${t}` : t;
			let o = n(a || "currentcolor");
			!o || o[3] <= 0 || i.length < 2 || t.push({
				x: i[0] ?? 0,
				y: i[1] ?? 0,
				blur: Math.max(0, i[2] ?? 0),
				spread: i[3] ?? 0,
				color: o
			});
		}
		if (r = t.length ? t : h, k.size >= O) {
			let e = k.keys().next().value;
			e !== void 0 && k.delete(e);
		}
		k.set(e, r);
	}
	if (t === 1 || r.length === 0) return r;
	let i = [];
	for (let e = 0; e < r.length; e += 1) {
		let n = r[e];
		i.push({
			x: n.x * t,
			y: n.y * t,
			blur: Math.max(0, n.blur * t),
			spread: n.spread * t,
			color: n.color
		});
	}
	return i;
}
function M(e) {
	if (e === "none" || e === "") return g;
	let t = A.get(e);
	if (t !== void 0) return t;
	let r = [];
	for (let t of v(e, ",")) {
		let e = [], i = "";
		for (let n of v(t, " ")) D(n) ? e.push(_(n)) : i = i ? `${i} ${n}` : n;
		let a = n(i || "currentcolor");
		if (!(!a || a[3] <= 0) && (r.push([
			e[0] ?? 0,
			e[1] ?? 0,
			Math.max(0, e[2] ?? 0),
			i
		]), r.length === 4)) break;
	}
	let i = r.length ? r : g;
	if (A.size >= O) {
		let e = A.keys().next().value;
		e !== void 0 && A.delete(e);
	}
	return A.set(e, i), i;
}
var N = /^matrix\(([^,]+),\s*([^,]+),\s*([^,]+),\s*([^,]+),/, P = /^matrix3d\(([^,]+),\s*([^,]+),\s*([^,]+),\s*[^,]+,\s*([^,]+),\s*([^,]+),/;
function F(e, t, n) {
	let r = 1;
	if (e !== "none") {
		let t = N.exec(e);
		if (t) r = Math.hypot(Number(t[1]), Number(t[2])) || 1;
		else {
			let t = P.exec(e);
			t && (r = Math.hypot(Number(t[1]), Number(t[2])) || 1);
		}
	}
	if (t !== "none" && t !== "") {
		let e = Number.parseFloat(t);
		Number.isFinite(e) && e > 0 && (r *= t.trim().split(/\s+/)[0]?.endsWith("%") ? e / 100 : e);
	}
	if (n && n !== "1" && n !== "normal") {
		let e = Number.parseFloat(n);
		Number.isFinite(e) && e > 0 && (r *= n.endsWith("%") ? e / 100 : e);
	}
	return r;
}
var I = (e, t, n = .01) => Math.abs(e.x - t.x) < n && Math.abs(e.y - t.y) < n && Math.abs(e.width - t.width) < n && Math.abs(e.height - t.height) < n, L = (e, t) => e.x < t.x + t.width && t.x < e.x + e.width && e.y < t.y + t.height && t.y < e.y + e.height, R = (e, t) => t.x >= e.x && t.y >= e.y && t.x + t.width <= e.x + e.width && t.y + t.height <= e.y + e.height, z = (e, t, n) => ({
	x: e.x - t,
	y: e.y - n,
	width: e.width + t * 2,
	height: e.height + n * 2
}), ee = (e, t, n) => ({
	x: e.x + t,
	y: e.y + n,
	width: e.width,
	height: e.height
}), B = (e, t) => e === t || e[0] === t[0] && e[1] === t[1] && e[2] === t[2] && e[3] === t[3], te = class {
	scrollers = /* @__PURE__ */ new Map();
	viewport;
	scrollerOf = /* @__PURE__ */ new WeakMap();
	clips = /* @__PURE__ */ new Map();
	clipOf = /* @__PURE__ */ new WeakMap();
	nextScroller = 2;
	nextClip = 1;
	changedScrollers = /* @__PURE__ */ new Set();
	changedClips = /* @__PURE__ */ new Set();
	chains = /* @__PURE__ */ new Map();
	constructor() {
		this.viewport = this.state(0, null, -1, 1), this.scrollers.set(0, this.viewport), this.scrollers.set(1, this.state(1, null, 0, 1)), this.changedScrollers.add(1);
	}
	state(e, t, n, r) {
		let i = t ? {
			x: t.scrollLeft,
			y: t.scrollTop
		} : e === 0 ? {
			x: scrollX,
			y: scrollY
		} : {
			x: 0,
			y: 0
		};
		return {
			id: e,
			el: t,
			parent: n,
			baseX: i.x,
			baseY: i.y,
			zoom: r,
			cull: null,
			clip: 0,
			sticky: /* @__PURE__ */ new Set(),
			moved: !1
		};
	}
	begin() {
		this.chains.clear();
	}
	own(e) {
		let t = this.scrollers.get(e);
		if (!t) return {
			x: 0,
			y: 0
		};
		if (e === 0) return {
			x: scrollX - t.baseX,
			y: scrollY - t.baseY
		};
		if (e === 1) {
			let e = this.own(0);
			return {
				x: -e.x,
				y: -e.y
			};
		}
		let n = t.el;
		return n ? {
			x: (n.scrollLeft - t.baseX) * t.zoom,
			y: (n.scrollTop - t.baseY) * t.zoom
		} : {
			x: 0,
			y: 0
		};
	}
	chain(e) {
		let t = this.chains.get(e);
		if (t) return t;
		let n = 0, r = 0, i = 0;
		for (let t = e; t >= 0 && i < 64; i += 1) {
			if (t !== e) {
				let e = this.chains.get(t);
				if (e) {
					n += e.x, r += e.y;
					break;
				}
			}
			let i = this.scrollers.get(t);
			if (!i) break;
			t === 0 ? (n += scrollX - i.baseX, r += scrollY - i.baseY) : t === 1 ? (n += this.viewport.baseX - scrollX, r += this.viewport.baseY - scrollY) : i.el && (n += (i.el.scrollLeft - i.baseX) * i.zoom, r += (i.el.scrollTop - i.baseY) * i.zoom), t = i.parent;
		}
		let a = {
			x: n,
			y: r
		};
		return this.chains.set(e, a), a;
	}
	normalise(e, t) {
		let n = this.chain(t);
		return {
			x: e.left + n.x,
			y: e.top + n.y,
			width: e.width,
			height: e.height
		};
	}
	scrollerFor(e) {
		let t = this.scrollerOf.get(e);
		return t === void 0 ? void 0 : this.scrollers.get(t);
	}
	ensureScroller(e, t, n, r) {
		let i = this.scrollerOf.get(e), a = i === void 0 ? void 0 : this.scrollers.get(i);
		return a ? a.parent !== t && (a.parent = t, this.changedScrollers.add(a.id), this.chains.clear()) : (a = this.state(this.nextScroller++, e, t, n), this.scrollers.set(a.id, a), this.scrollerOf.set(e, a.id), this.changedScrollers.add(a.id)), a.zoom = n, a.clip = r, a;
	}
	ensureClip(e, t, n, r, i) {
		let a = this.clipOf.get(e), o = a === void 0 ? void 0 : this.clips.get(a);
		if (o) return o.parent === t && o.scroller === n && I(o.rect, r) && B(o.radii, i) || (o.parent = t, o.scroller = n, o.rect = r, o.radii = i, this.changedClips.add(o.id)), o.id;
		let s = this.nextClip++;
		return this.clips.set(s, {
			id: s,
			el: e,
			parent: t,
			scroller: n,
			rect: r,
			radii: i
		}), this.clipOf.set(e, s), this.changedClips.add(s), s;
	}
	clipRect(e) {
		return this.clips.get(e)?.rect ?? null;
	}
	clipScroller(e) {
		return this.clips.get(e)?.scroller ?? 0;
	}
	shiftClip(e, t, n) {
		let r = this.clips.get(e);
		r && (r.rect = {
			x: r.rect.x + t,
			y: r.rect.y + n,
			width: r.rect.width,
			height: r.rect.height
		}, this.changedClips.add(e));
	}
	deltas() {
		let e = new Float32Array(this.scrollers.size * 3);
		return this.fillDeltas(e), e;
	}
	movedFrom(e) {
		if (e.length !== this.scrollers.size * 3) return !0;
		let t = scrollX, n = scrollY, r = this.viewport, i = 0;
		for (let a of this.scrollers.values()) {
			let o, s;
			if (a.id === 0 ? (o = t - a.baseX, s = n - a.baseY) : a.id === 1 ? (o = r.baseX - t, s = r.baseY - n) : a.el ? (o = (a.el.scrollLeft - a.baseX) * a.zoom, s = (a.el.scrollTop - a.baseY) * a.zoom) : (o = 0, s = 0), e[i] !== a.id || e[i + 1] !== Math.fround(o) || e[i + 2] !== Math.fround(s)) return !0;
			i += 3;
		}
		return !1;
	}
	fillDeltas(e) {
		let t = scrollX, n = scrollY, r = this.viewport, i = 0;
		for (let a of this.scrollers.values()) {
			let o, s;
			a.id === 0 ? (o = t - a.baseX, s = n - a.baseY) : a.id === 1 ? (o = r.baseX - t, s = r.baseY - n) : a.el ? (o = (a.el.scrollLeft - a.baseX) * a.zoom, s = (a.el.scrollTop - a.baseY) * a.zoom) : (o = 0, s = 0), e[i] = a.id, e[i + 1] = o, e[i + 2] = s, i += 3;
		}
	}
	prune() {
		for (let [e, t] of this.scrollers) t.el && !t.el.isConnected && (this.scrollers.delete(e), this.scrollerOf.delete(t.el));
		for (let [e, t] of this.clips) t.el.isConnected || (this.clips.delete(e), this.clipOf.delete(t.el), this.changedClips.delete(e));
	}
	hasChanges() {
		return this.changedScrollers.size > 0 || this.changedClips.size > 0;
	}
	take(e) {
		let t = [], n = [], r = e ? this.scrollers.keys() : this.changedScrollers.values();
		for (let e of r) {
			let n = this.scrollers.get(e);
			n && e !== 0 && t.push({
				id: e,
				parent: n.parent
			});
		}
		let i = e ? this.clips.keys() : this.changedClips.values();
		for (let e of i) {
			let t = this.clips.get(e);
			t && n.push({
				id: e,
				parent: t.parent,
				scroller: t.scroller,
				rect: t.rect,
				radii: t.radii
			});
		}
		return this.changedScrollers.clear(), this.changedClips.clear(), {
			scrollers: t,
			clips: n
		};
	}
};
// src/capture/order.ts
function V(e) {
	let t = [], n = [];
	H(e, t, n);
	for (let e = 0; e < n.length; e += 1) {
		let r = n[e];
		r && H(r, t, n);
	}
	return t;
}
function H(e, t, n) {
	for (let n of e.drafts) t.push(n);
	let r = [], i = [];
	W(e, i, r, n), r.length > 1 && r.sort((e, t) => e.z - t.z);
	let a = 0;
	for (; a < r.length && (r[a]?.z ?? 0) < 0; a += 1) U(r[a], t, n);
	for (let e of i) t.push(e);
	for (; a < r.length; a += 1) U(r[a], t, n);
}
function U(e, t, n) {
	if (e.context) H(e, t, n);
	else {
		for (let n of e.drafts) t.push(n);
		W(e, t, null, n);
	}
}
function W(e, t, n, r) {
	for (let i of e.children) if (i.kind === "text") for (let e of i.drafts) t.push(e);
	else if (i.state === "drawn") {
		if (i.top) r.push(i);
		else if (i.layered) n && (n.push(i), i.context || ne(i, n));
		else {
			for (let e of i.drafts) t.push(e);
			W(i, t, n, r);
		}
	}
}
function ne(e, t) {
	for (let n of e.children) n.kind === "text" || n.state !== "drawn" || n.top || (n.layered ? (t.push(n), n.context || ne(n, t)) : ne(n, t));
}
var G = 1024, re = 1e-4, K = 0xe8d4a51000, q = /* @__PURE__ */ new Int32Array(256), ie = /* @__PURE__ */ new Uint8Array(256), ae = [];
function oe(e, t) {
	let n = e.length;
	if (n === 0) return;
	let r = -Infinity, i = !0;
	for (let t = 0; t < n; t += 1) {
		let n = e[t]?.order ?? NaN;
		if (!Number.isFinite(n) || Math.abs(n) > K || n <= r) {
			i = !1;
			break;
		}
		r = n;
	}
	if (i) return;
	if (q.length < n) {
		let e = q.length;
		for (; e < n;) e *= 2;
		q = new Int32Array(e), ie = new Uint8Array(e);
	}
	let a = q, o = ie;
	a.fill(-1, 0, n), o.fill(0, 0, n);
	let s = ae;
	s.length = 0;
	for (let t = 0; t < n; t += 1) {
		let n = e[t]?.order ?? NaN;
		if (!Number.isFinite(n) || Math.abs(n) > K) continue;
		let r = 0, i = s.length;
		for (; r < i;) {
			let t = r + i >> 1;
			(e[s[t] ?? 0]?.order ?? 0) < n ? r = t + 1 : i = t;
		}
		r > 0 && (a[t] = s[r - 1] ?? -1), s[r] = t;
	}
	for (let e = s.length ? s[s.length - 1] ?? -1 : -1; e >= 0; e = a[e] ?? -1) o[e] = 1;
	s.length = 0;
	let c = (e, n) => {
		e.order !== n && (e.order = n, t(e));
	}, l = (t, n, r, i) => {
		let a = n - t;
		if (a <= 0) return !0;
		let o, s;
		if (!Number.isFinite(r) && !Number.isFinite(i)) o = 0, s = G;
		else if (!Number.isFinite(r)) o = i - G * (a + 1), s = G;
		else if (!Number.isFinite(i)) o = r, s = G;
		else if (s = (i - r) / (a + 1), o = r, s < re) return !1;
		for (let n = 0; n < a; n += 1) {
			let r = e[t + n];
			r && c(r, o + s * (n + 1));
		}
		return !0;
	}, u = !0, d = -1, f = -Infinity;
	for (let t = 0; t < n && u; t += 1) {
		if (!o[t]) continue;
		let n = e[t]?.order ?? 0;
		u = l(d + 1, t, f, n), d = t, f = n;
	}
	if (u &&= l(d + 1, n, f, Infinity), !u) for (let t = 0; t < n; t += 1) {
		let n = e[t];
		n && c(n, (t + 1) * G);
	}
}
// src/capture/ledger.ts
var se = class {
	store;
	live = /* @__PURE__ */ new Map();
	sent = /* @__PURE__ */ new Map();
	touched = /* @__PURE__ */ new Map();
	retired = /* @__PURE__ */ new Set();
	released = [];
	structural = !1;
	upserts = /* @__PURE__ */ new Map();
	removes = /* @__PURE__ */ new Set();
	constructor(e) {
		this.store = e;
	}
	adopt(e) {
		let t = this.touched.get(e.key) ?? this.live.get(e.key);
		t && !Number.isFinite(e.order) && (e.order = t.order), this.touched.set(e.key, e), e.kind === "bitmap" && this.store.acquire(e.res), t && Number.isFinite(e.order) || (this.structural = !0);
	}
	retire(e) {
		this.touched.get(e.key) === e && this.touched.delete(e.key), this.retired.add(e.key), e.kind === "bitmap" && this.released.push(e.res);
	}
	markStructural() {
		this.structural = !0;
	}
	touch(e) {
		this.touched.set(e.key, e);
	}
	get pending() {
		return this.touched.size > 0 || this.retired.size > 0 || this.upserts.size > 0 || this.removes.size > 0;
	}
	commit(e) {
		this.structural && e && oe(V(e), (e) => this.touched.set(e.key, e));
		for (let e of this.retired) !this.touched.has(e) && this.live.has(e) && (this.live.delete(e), this.upserts.delete(e), this.sent.delete(e) && this.removes.add(e));
		for (let e of this.touched.values()) this.live.set(e.key, e), this.emit(e);
		for (let e of this.released) this.store.release(e);
		this.touched.clear(), this.retired.clear(), this.released.length = 0, this.structural = !1;
	}
	ready(e) {
		if (e.waiting.size === 0) return;
		let t = [...e.waiting];
		e.waiting.clear();
		for (let n of t) {
			let t = this.live.get(n);
			t && t.kind === "bitmap" && t.res === e && this.emit(t);
		}
	}
	emit(e) {
		if (!Number.isFinite(e.order)) return;
		if (e.kind === "bitmap" && e.res.state !== "ready") {
			e.res.state === "pending" && e.res.waiting.add(e.key);
			return;
		}
		let t = this.sent.get(e.key);
		if (t && le(t, e)) return;
		let n = ce(e);
		this.sent.set(e.key, n), this.upserts.set(e.key, n), this.removes.delete(e.key);
	}
	take() {
		let e = this.upserts.size ? [...this.upserts.values()] : [], t = this.removes.size ? [...this.removes] : [];
		return this.upserts.clear(), this.removes.clear(), {
			upsert: e,
			remove: t
		};
	}
	clearSent() {
		this.sent.clear(), this.upserts.clear(), this.removes.clear();
	}
};
function ce(e) {
	return e.kind === "box" ? {
		kind: "box",
		key: e.key,
		owner: e.owner,
		order: e.order,
		scroller: e.scroller,
		clip: e.clip,
		opacity: e.opacity,
		rect: e.rect,
		radii: e.radii,
		fill: e.fill,
		border: e.border,
		borderColor: e.borderColor,
		shadows: e.shadows
	} : {
		kind: "bitmap",
		key: e.key,
		owner: e.owner,
		order: e.order,
		scroller: e.scroller,
		clip: e.clip,
		opacity: e.opacity,
		rect: e.rect,
		radii: e.radii,
		bitmap: e.res.bitmap,
		source: e.source
	};
}
var J = (e, t) => Math.abs(e - t) < .001;
function le(e, t) {
	if (e.kind !== t.kind || e.owner !== t.owner || e.order !== t.order || e.scroller !== t.scroller || e.clip !== t.clip || !J(e.opacity, t.opacity) || !J(e.rect.x, t.rect.x) || !J(e.rect.y, t.rect.y) || !J(e.rect.width, t.rect.width) || !J(e.rect.height, t.rect.height)) return !1;
	let n = e.radii, r = t.radii;
	if (n !== r && (!J(n[0], r[0]) || !J(n[1], r[1]) || !J(n[2], r[2]) || !J(n[3], r[3]))) return !1;
	if (e.kind === "bitmap" && t.kind === "bitmap") return e.bitmap === t.res.bitmap && J(e.source.x, t.source.x) && J(e.source.y, t.source.y) && J(e.source.width, t.source.width) && J(e.source.height, t.source.height);
	if (e.kind === "box" && t.kind === "box") {
		let n = e.fill, r = t.fill;
		if (n !== r && (n[0] !== r[0] || n[1] !== r[1] || n[2] !== r[2] || n[3] !== r[3])) return !1;
		let i = e.borderColor, a = t.borderColor;
		if (i !== a && (i[0] !== a[0] || i[1] !== a[1] || i[2] !== a[2] || i[3] !== a[3])) return !1;
		let o = e.border, s = t.border;
		if (o !== s && (!J(o[0], s[0]) || !J(o[1], s[1]) || !J(o[2], s[2]) || !J(o[3], s[3]))) return !1;
		let c = e.shadows, l = t.shadows;
		if (c === l) return !0;
		if (c.length !== l.length) return !1;
		for (let e = 0; e < c.length; e += 1) {
			let t = c[e], n = l[e];
			if (t.x !== n.x || t.y !== n.y || t.blur !== n.blur || t.spread !== n.spread || t.color[0] !== n.color[0] || t.color[1] !== n.color[1] || t.color[2] !== n.color[2] || t.color[3] !== n.color[3]) return !1;
		}
		return !0;
	}
	return !1;
}
// src/capture/media.ts
var ue = /* @__PURE__ */ new Map(), Y;
function de(e) {
	if (Y ??= new OffscreenCanvas(1, 1).getContext("2d", { willReadFrequently: !0 }), !Y) return !1;
	try {
		return Y.clearRect(0, 0, 1, 1), Y.drawImage(e, 0, 0, 1, 1, 0, 0, 1, 1), Y.getImageData(0, 0, 1, 1), !0;
	} catch {
		return Y = void 0, !1;
	}
}
var fe = (e) => {
	if (e.startsWith("data:") || e.startsWith("blob:") || e.startsWith("/") && !e.startsWith("//")) return !0;
	let t = typeof location < "u" ? location.origin : "";
	if (t && t !== "null" && e.startsWith(t)) {
		let n = e.charCodeAt(t.length);
		if (e.length === t.length || n === 47 || n === 63 || n === 35) return !0;
	}
	try {
		return new URL(e, location.href).origin === location.origin;
	} catch {
		return !1;
	}
}, pe = (e) => /\.(?:jpe?g|png|webp|avif|gif)(?:[?#]|$)/i.test(e), me = (e) => /^data:image\/svg\+xml[;,]/i.test(e);
function he(e, t) {
	if (fe(t) && !me(t) || e.crossOrigin !== null && pe(t)) return !0;
	let n = `${e.crossOrigin ?? ""}|${t}`, r = ue.get(n);
	if (r !== void 0) return r;
	let i = de(e);
	return ue.size > 2048 && ue.clear(), ue.set(n, i), i;
}
function ge(e) {
	if (e.srcObject) return !0;
	let t = e.currentSrc || e.src;
	return t ? fe(t) || e.crossOrigin !== null : !1;
}
var _e = /* @__PURE__ */ new WeakSet();
function ve(e) {
	return !_e.has(e);
}
function ye(e, t, n) {
	if (!e) return t / 2;
	switch (e) {
		case "left":
		case "top": return 0;
		case "right":
		case "bottom": return t;
		case "center": return t / 2;
	}
	let r = /^calc\(\s*(-?[\d.]+)%\s*([+-])\s*(-?[\d.]+)px\s*\)$/.exec(e);
	if (r) {
		let e = Number(r[3]) * n;
		return Number(r[1]) / 100 * t + (r[2] === "-" ? -e : e);
	}
	return e.endsWith("%") ? Number.parseFloat(e) / 100 * t : (b(e, t) ?? t / 2) * (e.endsWith("px") ? n : 1);
}
function be(e, t, n, r, i) {
	let a = r.width, o = r.height;
	if (!(a > 0 && o > 0 && n.width > 0 && n.height > 0)) return null;
	let s = n.width, c = n.height, l = Math.min(n.width / a, n.height / o), u = Math.max(n.width / a, n.height / o);
	switch (e) {
		case "contain":
			s = a * l, c = o * l;
			break;
		case "cover":
			s = a * u, c = o * u;
			break;
		case "none":
			s = a * i, c = o * i;
			break;
		case "scale-down": {
			let e = Math.min(l, i);
			s = a * e, c = o * e;
			break;
		}
	}
	let d, f;
	if (t === "50% 50%") d = n.x + (n.width - s) * .5, f = n.y + (n.height - c) * .5;
	else {
		let [e = "50%", r = "50%"] = v(t, " ");
		d = n.x + ye(e, n.width - s, i), f = n.y + ye(r, n.height - c, i);
	}
	let p = Math.max(n.x, d), m = Math.max(n.y, f), h = Math.min(n.x + n.width, d + s), g = Math.min(n.y + n.height, f + c);
	if (h <= p || g <= m) return null;
	let _ = a / s, y = o / c;
	return {
		dest: {
			x: p,
			y: m,
			width: h - p,
			height: g - m
		},
		source: {
			x: (p - d) * _,
			y: (m - f) * y,
			width: (h - p) * _,
			height: (g - m) * y
		},
		object: {
			width: s,
			height: c
		}
	};
}
var xe = 4096;
function Se(e, t, n, r) {
	let i = Math.max(1, t.width * n), a = r ? i / e.width : Math.min(1, i / e.width);
	return a = Math.min(a, xe / e.width, xe / e.height), {
		width: Math.max(1, Math.round(e.width * a)),
		height: Math.max(1, Math.round(e.height * a))
	};
}
var Ce = (e) => /\.svgz?(\?|#|$)/i.test(e) || e.startsWith("data:image/svg");
function we(e, t) {
	let n = Ce(e.currentSrc || e.src);
	return e.naturalWidth > 0 && e.naturalHeight > 0 ? {
		width: e.naturalWidth,
		height: e.naturalHeight,
		vector: n
	} : {
		width: Math.max(1, t.width),
		height: Math.max(1, t.height),
		vector: !0
	};
}
var X = null, Te = null, Ee = { premultiplyAlpha: "premultiply" };
function De(e, t, n) {
	return e instanceof HTMLImageElement ? e.naturalWidth === t && e.naturalHeight === n : e instanceof HTMLVideoElement ? e.videoWidth === t && e.videoHeight === n : e.width === t && e.height === n;
}
async function Oe(e, t, n) {
	try {
		let r = await createImageBitmap(e, De(e, t, n) ? Ee : {
			resizeWidth: t,
			resizeHeight: n,
			resizeQuality: "high",
			premultiplyAlpha: "premultiply"
		});
		return e instanceof HTMLImageElement || de(r) ? r : (r.close(), e instanceof HTMLCanvasElement && _e.add(e), null);
	} catch {
		try {
			X ? (X.width = t, X.height = n) : (X = new OffscreenCanvas(t, n), Te = X.getContext("2d"));
			let r = Te;
			if (!r) return null;
			r.drawImage(e, 0, 0, t, n);
			let i = c(X);
			return de(i) ? i : (i.close(), null);
		} catch {
			return null;
		}
	}
}
var ke = 512, Ae = /* @__PURE__ */ new Map();
function je(e, t, n) {
	let r = Ae.get(e);
	if (!r) {
		if (Ae.size >= ke) {
			for (let [e, t] of Ae) if (t.state !== "loading" && (Ae.delete(e), Ae.size < ke)) break;
		}
		let t = new Image();
		fe(e) || (t.crossOrigin = "anonymous"), t.decoding = "async";
		let n = {
			image: t,
			state: "loading",
			waiting: /* @__PURE__ */ new Map()
		};
		r = n, Ae.set(e, n), t.src = e, t.decode().then(() => {
			n.state = he(t, e) ? "ready" : "failed";
			for (let [e, t] of n.waiting) t(e);
			n.waiting.clear();
		}, () => {
			n.state = "failed", n.waiting.clear();
		});
	}
	return r.state === "ready" ? r.image : (r.state === "loading" && r.waiting.set(t, n), null);
}
// src/capture/sources.ts
var Me = class {
	store;
	onFrame;
	invalidate;
	bindings = /* @__PURE__ */ new Map();
	next = 1;
	constructor(e, t, n) {
		this.store = e, this.onFrame = t, this.invalidate = n;
	}
	resourceOf(e, t) {
		let n = this.bindings.get(e);
		return n ? (t && (n.size = t), n.resume(), n.resource) : null;
	}
	add(e) {
		let t = this.bindings.get(e);
		if (t) return () => this.remove(e, t);
		let n = this.store.owned(`source|${this.next++}`), r = !1, i = [], a = {
			element: e,
			resource: n,
			size: null,
			busy: !1,
			resume: () => {},
			stop: () => {
				r = !0;
				for (let e of i) e();
			}
		};
		this.bindings.set(e, a);
		let o = () => {
			if (r || a.busy || n.state === "ready" && n.refs === 0) return;
			let t = e instanceof HTMLVideoElement ? e : null, i = t ? {
				width: t.videoWidth,
				height: t.videoHeight
			} : {
				width: e.width,
				height: e.height
			};
			if (!(i.width > 0 && i.height > 0) || (t ? !ge(t) || t.readyState < 2 : !ve(e))) return;
			let o = a.size ?? i;
			a.busy = !0, Oe(e, o.width, o.height).then((t) => {
				if (a.busy = !1, !t) return;
				if (r) {
					t.close();
					return;
				}
				let i = n.state === "ready" && (n.width !== t.width || n.height !== t.height), o = n.state !== "ready";
				this.store.replace(n, t), (i || o) && this.invalidate(e), this.onFrame();
			}, () => {
				a.busy = !1;
			});
		};
		if (e instanceof HTMLVideoElement) {
			if (typeof e.requestVideoFrameCallback == "function") {
				let t = 0, n = () => {
					r || (t = e.requestVideoFrameCallback(n), o());
				};
				t = e.requestVideoFrameCallback(n), i.push(() => e.cancelVideoFrameCallback(t));
			} else {
				let t = 0, s = () => {
					t = 0, r || e.paused || e.ended || (n.state !== "ready" || n.refs !== 0) && (o(), t = requestAnimationFrame(s));
				}, c = () => {
					r || t || e.paused || e.ended || (t = requestAnimationFrame(s));
				};
				a.resume = c, e.addEventListener("play", c), i.push(() => {
					e.removeEventListener("play", c), cancelAnimationFrame(t);
				}), c();
			}
			let t = () => o();
			e.addEventListener("seeked", t), e.addEventListener("loadeddata", t), i.push(() => {
				e.removeEventListener("seeked", t), e.removeEventListener("loadeddata", t);
			});
		} else {
			let t = 0, s = !0, c = () => {
				t = 0, !r && s && (n.state !== "ready" || n.refs !== 0) && (o(), t = requestAnimationFrame(c));
			};
			a.resume = () => {
				!r && s && !t && (t = requestAnimationFrame(c));
			};
			let l = typeof IntersectionObserver < "u" ? new IntersectionObserver((e) => {
				s = e.some((e) => e.isIntersecting), s && !t && (n.state !== "ready" || n.refs > 0) && (t = requestAnimationFrame(c));
			}) : null;
			l?.observe(e), i.push(() => {
				l?.disconnect(), cancelAnimationFrame(t);
			}), t = requestAnimationFrame(c);
		}
		return o(), this.invalidate(e), () => this.remove(e, a);
	}
	remove(e, t) {
		this.bindings.get(e) === t && (t.stop(), this.bindings.delete(e), this.store.drop(t.resource), this.invalidate(e));
	}
	dispose() {
		for (let e of this.bindings.values()) e.stop();
		this.bindings.clear();
	}
}, Ne = [
	"opacity",
	"color",
	"clip-rule",
	"paint-order",
	"vector-effect",
	"visibility",
	"font-size"
], Pe = ["fill-opacity", "fill-rule"], Fe = [
	"stroke-width",
	"stroke-opacity",
	"stroke-linecap",
	"stroke-linejoin",
	"stroke-dasharray",
	"stroke-dashoffset",
	"stroke-miterlimit"
], Ie = ["stop-color", "stop-opacity"], Le = ["flood-color", "flood-opacity"], Re = [
	"font-family",
	"font-weight",
	"font-style",
	"text-anchor",
	"dominant-baseline",
	"letter-spacing"
], ze = /* @__PURE__ */ new WeakMap(), Be = /* @__PURE__ */ new WeakMap(), Ve = null, He = null, Ue = null;
function We(e) {
	ze.set(e, (ze.get(e) ?? 0) + 1);
}
var Ge = /url\(\s*["']?#([^"')\s]+)["']?\s*\)/g;
function Ke(e, t, n, r) {
	let i = `${ze.get(e) ?? 0}|${t.color}|${t.fill}|${t.stroke}|${t.strokeWidth}|${t.opacity}|${Math.round(n * 100)}|${Math.round(r * 100)}`, a = Be.get(e);
	if (a && a.signature === i) return a.markup;
	let o = e.cloneNode(!0), s = e.querySelectorAll("*"), c = o.querySelectorAll("*"), l = s.length + 1, u = !1, d = !1;
	for (let e = 0; e < s.length; e += 1) {
		let t = s[e].localName;
		if (t === "use") {
			d = !0, u = !0;
			break;
		}
		(t === "text" || t === "tspan" || t === "textPath" || t === "textpath") && (u = !0);
	}
	for (let n = 0; n < l; n += 1) {
		let r = n === 0 ? e : s[n - 1], i = n === 0 ? o : c[n - 1];
		if (!r || !i || !(i instanceof SVGElement)) continue;
		let a = n === 0 ? t : getComputedStyle(r);
		if (a.display === "none") {
			i.setAttribute("display", "none");
			continue;
		}
		let l = n === 0 ? "" : r.getAttribute("style") ?? "";
		l && !l.trimEnd().endsWith(";") && (l += ";");
		let f = !d && n > 0 && r.childElementCount === 0, p = a.getPropertyValue("fill");
		if (p && (l += `fill:${p};`), !f || p !== "none") for (let e of Pe) {
			let t = a.getPropertyValue(e);
			t && (l += `${e}:${t};`);
		}
		let m = a.getPropertyValue("stroke");
		if (m && (l += `stroke:${m};`), !f || m !== "none") for (let e of Fe) {
			let t = a.getPropertyValue(e);
			t && (l += `${e}:${t};`);
		}
		for (let e of Ne) {
			let t = a.getPropertyValue(e);
			t && (l += `${e}:${t};`);
		}
		let h = r.localName;
		if (h === "stop") for (let e of Ie) {
			let t = a.getPropertyValue(e);
			t && (l += `${e}:${t};`);
		}
		else if (h === "feFlood" || h === "feflood" || h === "feDropShadow" || h === "fedropshadow") for (let e of Le) {
			let t = a.getPropertyValue(e);
			t && (l += `${e}:${t};`);
		}
		if (u) for (let e of Re) {
			let t = a.getPropertyValue(e);
			t && (l += `${e}:${t};`);
		}
		if (n > 0 && !r.hasAttribute("transform")) {
			let e = a.transform;
			e !== "none" && (l += `transform:${e};transform-origin:${a.transformOrigin};transform-box:${a.transformBox};`);
		}
		i.setAttribute("style", l);
	}
	o.setAttribute("xmlns", "http://www.w3.org/2000/svg"), o.setAttribute("width", `${n}`), o.setAttribute("height", `${r}`), o.removeAttribute("class"), Ve ??= new XMLSerializer();
	let f = Ve.serializeToString(o);
	if (d || f.includes("url(")) {
		let t = /* @__PURE__ */ new Set();
		if (d) for (let e = 0; e < c.length; e += 1) {
			let n = c[e];
			if (n.localName !== "use") continue;
			let r = n.getAttribute("href") ?? n.getAttribute("xlink:href") ?? "";
			r.startsWith("#") && t.add(r.slice(1));
		}
		if (f.includes("url(")) for (let e of f.matchAll(Ge)) e[1] && t.add(e[1]);
		if (t.size) {
			let n = [];
			for (let r of t) {
				if (o.querySelector(`#${CSS.escape(r)}`)) continue;
				let t = e.ownerDocument.getElementById(r);
				t && t !== e && !t.contains(e) && n.push(t.cloneNode(!0));
			}
			if (n.length) {
				let t = e.ownerDocument.createElementNS("http://www.w3.org/2000/svg", "defs");
				for (let e of n) t.appendChild(e);
				o.insertBefore(t, o.firstChild), f = Ve.serializeToString(o);
			}
		}
	}
	return Be.set(e, {
		signature: i,
		markup: f
	}), f;
}
async function qe(e, t, n) {
	let r = new Image();
	r.decoding = "async", r.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(e)}`;
	try {
		await r.decode();
	} catch {
		return null;
	}
	He ? (He.width = t, He.height = n) : (He = new OffscreenCanvas(t, n), Ue = He.getContext("2d"));
	let i = Ue;
	return i ? (i.drawImage(r, 0, 0, t, n), c(He)) : null;
}
// src/capture/text.ts
function Je(e) {
	return e.fontKey ?? `${e.font}|${e.letterSpacing}|${e.wordSpacing}|${e.stretch}|${e.caps}|${e.kerning}`;
}
function Ye(e) {
	let t = 0;
	for (let n = 0; n < e.length; n += 1) {
		let r = e.charCodeAt(n);
		if (r >= 55296 && r <= 56319 && n + 1 < e.length) {
			let t = e.charCodeAt(n + 1);
			t >= 56320 && t <= 57343 && (n += 1);
		}
		t += 1;
	}
	return t;
}
var Xe = {
	"50%": "ultra-condensed",
	"62.5%": "extra-condensed",
	"75%": "condensed",
	"87.5%": "semi-condensed",
	"100%": "normal",
	"112.5%": "semi-expanded",
	"125%": "expanded",
	"150%": "extra-expanded",
	"200%": "ultra-expanded"
};
function Ze(e, t) {
	let r = e.webkitTextFillColor || e.color, i = n(r);
	if (!i || i[3] <= 0) return null;
	let a = _(e.fontSize);
	if (!(a > 0)) return null;
	let o = e.fontStyle, s = o.startsWith("oblique") ? "oblique" : o, c = e.fontVariantCaps || "normal", l = e.fontStretch, u = Xe[l] ?? (l.endsWith("%") ? "normal" : l || "normal"), d = e.fontWeight, f = `${s} ${c === "small-caps" ? "small-caps " : ""}${d} ${a}px ${e.fontFamily}`, p = e.letterSpacing, m = p === "normal" ? 0 : _(p), h = e.wordSpacing, g = h === "normal" ? 0 : _(h), v = e.textAlign, y = v === "justify", b = e.whiteSpace, x = e.textTransform, S = e.direction === "rtl" ? "rtl" : "ltr", C = e.fontKerning || "auto", w = M(e.textShadow), T = Number.parseFloat(e.tabSize) || 8, E = "";
	for (let e = 0; e < t.length; e += 1) {
		let n = t[e];
		e > 0 && (E += ";"), E += `${n.underline ? "u" : ""}${n.overline ? "o" : ""}${n.lineThrough ? "s" : ""}${n.color}/${n.thickness}/${n.offset}`;
	}
	let D = "";
	for (let e = 0; e < w.length; e += 1) {
		let t = w[e];
		e > 0 && (D += ","), D += `${t[0]} ${t[1]} ${t[2]} ${t[3]}`;
	}
	let O = `${f}|${m}|${g}|${u}|${c}|${C}`;
	return {
		font: f,
		size: a,
		color: r,
		direction: S,
		letterSpacing: m,
		wordSpacing: g,
		justify: y,
		align: v,
		whiteSpace: b,
		transform: x,
		stretch: u,
		caps: c,
		kerning: C,
		shadows: w,
		decorations: t,
		tabSize: T,
		key: `${f}|${r}|${S}|${m}|${g}|${u}|${c}|${C}|${D}|${E}`,
		fontKey: O
	};
}
var Qe = null, $e = "";
function et() {
	return Qe ||= new OffscreenCanvas(1, 1).getContext("2d"), Qe;
}
function tt(e, t) {
	e.font = t.font, e.fontKerning = t.kerning === "none" ? "none" : t.kerning === "normal" ? "normal" : "auto", e.fontStretch = t.stretch, t.caps !== "small-caps" && (e.fontVariantCaps = t.caps), e.letterSpacing = `${t.letterSpacing}px`, e.wordSpacing = `${t.wordSpacing}px`;
}
var nt = () => {
	let e = et();
	return !!e && "letterSpacing" in e && "wordSpacing" in e;
}, rt = null, it = () => rt ??= nt(), at = /* @__PURE__ */ new Map();
function ot(e) {
	let t = at.get(e.font);
	if (t) return t;
	let n = et(), r = {
		ascent: e.size * .8,
		descent: e.size * .2,
		xHeight: e.size * .5
	};
	if (n) {
		n.font = e.font, $e = "";
		let t = n.measureText("Hxg"), i = n.measureText("x"), a = t.fontBoundingBoxAscent, o = t.fontBoundingBoxDescent;
		r = {
			ascent: Number.isFinite(a) && a > 0 ? a : t.actualBoundingBoxAscent || e.size * .8,
			descent: Number.isFinite(o) && o >= 0 ? o : t.actualBoundingBoxDescent || e.size * .2,
			xHeight: i.actualBoundingBoxAscent || e.size * .5
		};
	}
	if (at.size >= 512) {
		let e = at.keys().next().value;
		e !== void 0 && at.delete(e);
	}
	return at.set(e.font, r), r;
}
function Z(e, t) {
	let n = et();
	if (!n) return e.length * t.size * .5;
	let r = Je(t);
	$e !== r && (tt(n, t), $e = r);
	let i = n.measureText(e).width;
	return it() || t.letterSpacing === 0 ? i : i + t.letterSpacing * Ye(e);
}
function st() {
	at.clear(), $e = "";
}
function ct(e) {
	let t = [], n = null;
	for (let r = 0; r < e.length; r += 1) {
		let i = e[r];
		!i || i.width <= 0 || i.height <= 0 || (n && Math.min(n.bottom, i.bottom) - Math.max(n.top, i.top) > Math.min(n.bottom - n.top, i.height) * .5 ? (n.left = Math.min(n.left, i.left), n.right = Math.max(n.right, i.right), n.top = Math.min(n.top, i.top), n.bottom = Math.max(n.bottom, i.bottom)) : (n = {
			left: i.left,
			right: i.right,
			top: i.top,
			bottom: i.bottom
		}, t.push(n)));
	}
	return t;
}
function lt(e) {
	return e <= 32 ? e === 32 || e >= 9 && e <= 13 : e === 160 || e === 5760 || e >= 8192 && e <= 8202 || e === 8232 || e === 8233 || e === 8239 || e === 8287 || e === 12288 || e === 65279;
}
function ut(e) {
	let t = [];
	for (let n = 0; n < e.length; n += 1) {
		let r = e.charCodeAt(n);
		if (!lt(r) && (t.push(n), r >= 55296 && r <= 56319)) {
			let t = e.charCodeAt(n + 1);
			t >= 56320 && t <= 57343 && (n += 1);
		}
	}
	return t;
}
function dt(e, t, n, r, i) {
	let a = t.data, o = n.length, s = Array(o + 1).fill(-1);
	if (s[0] = 0, s[o] = a.length, o <= 1) return s;
	let c = i === "pre" ? ft(a, n.length) : null;
	if (c) return c;
	let l = ut(a), u = l.length, d = /* @__PURE__ */ new Map(), f = (e) => {
		let t = 0, r = o - 1;
		for (; t < r;) {
			let i = t + r + 1 >> 1;
			(n[i]?.top ?? 0) <= e ? t = i : r = i - 1;
		}
		return t;
	}, p = (n) => {
		let r = d.get(n);
		if (r !== void 0) return r;
		let i = l[n] ?? a.length, o = a.codePointAt(i) ?? 0;
		e.setStart(t, i), e.setEnd(t, Math.min(a.length, i + (o > 65535 ? 2 : 1)));
		let s = e.getClientRects(), c = -1;
		for (let e = 0; e < s.length; e += 1) {
			let t = s[e];
			if (t && t.height > 0) {
				c = f((t.top + t.bottom) / 2);
				break;
			}
		}
		return d.set(n, c), c;
	}, m = (e, t, n) => {
		let r = t, i = u;
		if (r >= u) return u;
		let a = Math.min(u - 1, Math.max(r, n));
		if (p(a) >= e) {
			i = a;
			for (let t = 1;; t *= 2) {
				let n = a - t;
				if (n < r) break;
				if (p(n) < e) {
					r = n + 1;
					break;
				}
				i = n, a = n;
			}
		} else {
			r = a + 1;
			for (let t = 1;; t *= 2) {
				let n = a + t;
				if (n >= u) break;
				if (p(n) >= e) {
					i = n;
					break;
				}
				r = n + 1, a = n;
			}
		}
		for (; r < i;) {
			let t = r + i >> 1;
			p(t) >= e ? i = t : r = t + 1;
		}
		return r;
	}, h = u / o, g = !0;
	for (let e = 1; e < r.length; e += 1) if (r[e] <= r[e - 1]) {
		g = !1;
		break;
	}
	let _;
	if (g) {
		_ = [];
		let e = -1;
		for (let t = 0; t < r.length; t += 1) {
			let n = r[t];
			n > 0 && n !== e && (_.push(n), e = n), n + 1 < o && n + 1 !== e && (_.push(n + 1), e = n + 1);
		}
	} else {
		let e = /* @__PURE__ */ new Set();
		for (let t of r) t > 0 && e.add(t), t + 1 < o && e.add(t + 1);
		_ = [...e].sort((e, t) => e - t);
	}
	let v = 0, y = 0;
	for (let e of _) {
		let t = v + Math.round(h * (e - y)), n = m(e, v, t);
		s[e] = n < u ? l[n] ?? a.length : a.length, v = n, y = e;
	}
	return s;
}
function ft(e, t) {
	if (!e.includes("\n")) return null;
	let n = [], r = 0;
	for (let t of e.split("\n")) t.length > 0 && n.push(r), r += t.length + 1;
	return n.length === t ? (n.push(e.length), n) : null;
}
function pt(e, t, n) {
	e.setStart(t, n), e.setEnd(t, n + 1);
	let r = e.getClientRects();
	for (let e = 0; e < r.length; e += 1) if ((r[e]?.width ?? 0) > .5) return !0;
	return !1;
}
var mt = /[\t\n\r\f ]+/g;
function ht(e) {
	let t = !1;
	for (let n = 0; n < e.length; n += 1) {
		let r = e.charCodeAt(n);
		if (r === 32) {
			if (t) return !0;
			t = !0;
		} else if (r === 9 || r === 10 || r === 13 || r === 12) return !0;
		else t = !1;
	}
	return !1;
}
function gt(e, t, n, r) {
	let i = e, a = t.whiteSpace;
	a === "pre" || a === "pre-wrap" || a === "break-spaces" ? ((i.includes("\n") || i.includes("\r")) && (i = i.replace(/\r?\n/g, "")), i.includes("	") && (i = _t(i, t.tabSize))) : (ht(i) && (i = i.replace(mt, " ")), !n && i.startsWith(" ") && (i = i.slice(1)));
	let o = i.length;
	for (; o > 0 && lt(i.charCodeAt(o - 1));) --o;
	if (o < i.length && (i = i.slice(0, o)), i.includes("­")) {
		let e = !r && i.endsWith("­");
		i = i.replaceAll("­", "") + (e ? "-" : "");
	}
	return Bt(i, t.transform);
}
function _t(e, t) {
	let n = "", r = 0;
	for (let i of e) if (i === "	") {
		let e = t - r % t;
		n += " ".repeat(e), r += e;
	} else n += i, r += 1;
	return n;
}
function vt(e, t, n) {
	if (Z(e, t) <= n + .5) return e;
	let r = !1;
	for (let t = 0; t < e.length; t += 1) {
		let n = e.charCodeAt(t);
		if (n >= 55296 && n <= 56319) {
			r = !0;
			break;
		}
	}
	if (!r) {
		let r = 0, i = e.length;
		for (; r < i;) {
			let a = r + i + 1 >> 1;
			Z(`${e.slice(0, a)}…`, t) <= n + .5 ? r = a : i = a - 1;
		}
		return `${e.slice(0, r)}…`;
	}
	let i = [0];
	for (let t = 0; t < e.length; t += 1) {
		let n = e.charCodeAt(t);
		if (n >= 55296 && n <= 56319 && t + 1 < e.length) {
			let n = e.charCodeAt(t + 1);
			n >= 56320 && n <= 57343 && (t += 1);
		}
		i.push(t + 1);
	}
	let a = 0, o = i.length - 1;
	for (; a < o;) {
		let r = a + o + 1 >> 1;
		Z(`${e.slice(0, i[r])}…`, t) <= n + .5 ? a = r : o = r - 1;
	}
	return `${e.slice(0, i[a])}…`;
}
var yt = (e) => {
	for (let t = 0; t < e.length; t += 1) if (!lt(e.charCodeAt(t))) return !0;
	return !1;
};
function bt(e, t) {
	return t * (Math.abs(e - 1) < .01 ? 1 : Math.min(4, Math.max(.125, Math.round(e * 8) / 8)));
}
var xt = (e, t) => {
	let n = e * t;
	return Math.round((n - Math.floor(n)) * 4) / 4;
}, St = (e) => e.subpixel !== !1 && Math.abs(e.zoom - 1) < .01 ? xt(e.box.x, e.dpr) : 0;
function Ct(e) {
	let t = bt(e.zoom, e.dpr), n = Math.round(e.box.width / e.zoom * 4), r = Math.round(e.box.height / e.zoom * 4), i = St(e);
	return `t|${e.text}|${e.style.key}|${t}|${n}x${r}|${i}|${+!!e.fill}`;
}
var wt = null, Tt = null, Et = null, Dt = null, Ot = 8192;
function kt(e) {
	let { style: t, zoom: n } = e, r = bt(n, e.dpr), i = e.box.width / n, a = e.box.height / n, o = ot(t), s = a * (o.ascent / (o.ascent + o.descent || 1)), c = 0, l = 0, u = 0, d = 0;
	for (let [e, n, r] of t.shadows) c = Math.max(c, r - e), l = Math.max(l, r + e), u = Math.max(u, r - n), d = Math.max(d, r + n);
	let f = t.size * .35, p = t.size * .3 + u, m = t.size * .4 + d;
	(i + f * 2 + c + l) * r > Ot && (r = Ot / (i + f * 2 + c + l));
	let h = Math.ceil((f + c) * r), g = Math.ceil(p * r), _ = St(e), v = Math.max(1, h + Math.ceil(i * r + _) + Math.ceil((f + l) * r)), y = g + Math.round(s * r), b = Math.max(1, y + Math.ceil((a - s + m) * r));
	if (b > Ot) return null;
	let x = (h + _) / r;
	return {
		scale: r,
		width: i,
		height: a,
		left: h,
		phase: _,
		baseline: y,
		ascent: s,
		pixelWidth: v,
		pixelHeight: b,
		meta: {
			left: x,
			baseline: y,
			ascent: s,
			scale: r
		}
	};
}
function At(e, t, n, r, i, a, o) {
	let { style: s } = t, { scale: c, width: l, baseline: u, pixelWidth: d, pixelHeight: f } = n, p = o && s.shadows.length > 0;
	p && (e.save(), e.setTransform(1, 0, 0, 1, 0, 0), e.beginPath(), e.rect(r, i, d, f), e.clip()), e.setTransform(c, 0, 0, c, r, i);
	let m = Je(s);
	(p || a !== m) && (tt(e, s), e.textBaseline = "alphabetic", e.textAlign = "start", a = m), e.direction = s.direction, e.fillStyle = s.color;
	let h = n.meta.left, g = u / c, _ = s.direction === "rtl", v = _ ? h + l : h, y = t.text, b = 0;
	if (t.fill && y.includes(" ")) {
		let e = Z(y, s), t = y.split(" ").length - 1;
		l - e > .5 && t > 0 && (b = (l - e) / t);
	}
	let x = (t) => {
		b > 0 && !it() ? It(e, y, s, v + t, g, b, _) : (b > 0 && (e.wordSpacing = `${s.wordSpacing + b}px`), s.letterSpacing !== 0 && !it() && !_ ? Rt(e, y, s, v + t, g) : e.fillText(y, v + t, g));
	};
	if (s.shadows.length) {
		for (let t = s.shadows.length - 1; t >= 0; --t) {
			let n = s.shadows[t];
			n && (e.shadowColor = n[3], e.shadowBlur = n[2] * c, e.shadowOffsetX = (n[0] + 4096) * c, e.shadowOffsetY = n[1] * c, x(-4096));
		}
		e.shadowColor = "transparent", e.shadowBlur = 0, e.shadowOffsetX = 0, e.shadowOffsetY = 0;
	}
	if (x(0), b > 0 && it() && (e.wordSpacing = `${s.wordSpacing}px`), s.decorations.length) {
		let t = ot(s);
		for (let n of s.decorations) {
			e.fillStyle = n.color;
			let r = n.thickness > 0 ? n.thickness : Math.max(1 / c, s.size / 14), i = h;
			if (n.underline) {
				let t = g + Math.max(1 / c, s.size * .09) + n.offset;
				e.fillRect(i, Pt(t, c), l, Ft(r, c));
			}
			n.overline && e.fillRect(i, Pt(g - t.ascent, c), l, Ft(r, c)), n.lineThrough && e.fillRect(i, Pt(g - t.xHeight / 2 - r / 2, c), l, Ft(r, c));
		}
	}
	return p ? (e.restore(), "") : a;
}
function jt(e, t) {
	if (typeof OffscreenCanvas > "u") return null;
	let n = t ?? kt(e);
	if (!n) return null;
	wt ? (wt.width = n.pixelWidth, wt.height = n.pixelHeight) : (wt = new OffscreenCanvas(n.pixelWidth, n.pixelHeight), Tt = wt.getContext("2d"));
	let r = Tt;
	return !wt || !r ? null : (At(r, e, n, 0, 0, "", !1), {
		image: c(wt),
		meta: n.meta
	});
}
function Mt(e, t, n) {
	if (typeof OffscreenCanvas > "u" || !e.length) return null;
	Et ? (Et.width = t, Et.height = n) : (Et = new OffscreenCanvas(t, n), Dt = Et.getContext("2d"));
	let r = Dt;
	if (!Et || !r) return null;
	let i = e.length > 1 ? [...e].sort(Nt) : e, a = "";
	for (let e = 0; e < i.length; e += 1) {
		let t = i[e];
		a = At(r, t.run, t.layout, t.x, t.y, a, !0);
	}
	return c(Et);
}
function Nt(e, t) {
	let n = Je(e.run.style), r = Je(t.run.style);
	if (n !== r) return n < r ? -1 : 1;
	let i = e.run.style.key, a = t.run.style.key;
	return i < a ? -1 : +(i > a);
}
var Pt = (e, t) => Math.round(e * t) / t, Ft = (e, t) => Math.max(1, Math.round(e * t)) / t;
function It(e, t, n, r, i, a, o) {
	let s = t.split(" "), c = Z(" ", n) + a, l = r;
	for (let t of s) {
		t && e.fillText(t, l, i);
		let r = Z(t, n) + c;
		l += o ? -r : r;
	}
}
var Lt = typeof Intl < "u" && "Segmenter" in Intl ? new Intl.Segmenter(void 0, { granularity: "grapheme" }) : null;
function Rt(e, t, n, r, i) {
	let a = Lt ? Array.from(Lt.segment(t), (e) => e.segment) : [...t], o = r;
	for (let t of a) e.fillText(t, o, i), o += Z(t, n);
}
function zt(e, t, n, r, i) {
	let a = t / r.scale, o = e.x - r.left * t, s = e.y + r.ascent * t - r.baseline * a;
	return Math.abs(t - 1) < .01 && (o = Math.round(o * n) / n, s = Math.round((e.y + r.ascent) * n) / n - r.baseline / r.scale), {
		x: o,
		y: s,
		width: i.width * a,
		height: i.height * a
	};
}
function Bt(e, t) {
	switch (t) {
		case "uppercase": return e.toUpperCase();
		case "lowercase": return e.toLowerCase();
		case "capitalize": return e.replace(/(^|[\s\p{P}])(\p{Ll})/gu, (e, t, n) => t + n.toUpperCase());
		default: return e;
	}
}
// src/capture/paint.ts
var Vt = /^url\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'|([^)]*))\s*\)$/, Ht = /^(repeating-)?(linear|radial|conic)-gradient\(/, Ut = 4194304, Wt = 384, Gt = (e, t) => e[t] ?? e[t % Math.max(1, e.length)] ?? "", Kt = null, qt = null, Q = null, Jt = null, Yt = (e) => e.includes(",") ? v(e, ",") : [e], Xt = (e, t, n, r, i, a, o, s, c, l, u) => {
	if (e === "border-box") return {
		x: 0,
		y: 0,
		width: t,
		height: n
	};
	let d = e === "content-box" ? r + s : r, f = e === "content-box" ? i + c : i, p = e === "content-box" ? a + l : a, m = e === "content-box" ? o + u : o;
	return {
		x: m,
		y: d,
		width: Math.max(0, t - f - m),
		height: Math.max(0, n - d - p)
	};
};
function Zt(e, t, n, r, i, a, o, s, l) {
	if (!(r > 0 && i > 0)) return null;
	let u = v(n, ",");
	if (!u.length) return null;
	let d = t.backgroundSize, f = t.backgroundPositionX, p = t.backgroundPositionY, m = t.backgroundRepeat, h = t.backgroundOrigin, g = t.backgroundClip, y = Yt(d), b = Yt(f), x = Yt(p), S = Yt(m), C = Yt(h), w = Yt(g), T = [], E = "", D = !1, O = !0;
	for (let t = 0; t < u.length; t += 1) {
		let n = u[t] ?? "none", r = Gt(w, t) || "border-box";
		if (n === "none" || r === "text") continue;
		let i = null, a = null, o = Vt.exec(n);
		if (o) {
			if (i = (o[1] ?? o[2] ?? o[3] ?? "").replace(/\\(.)/g, "$1").trim(), !i || (a = je(i, e, l), !a)) continue;
			E += `${a.naturalWidth}x${a.naturalHeight};`, O = !1;
		} else if (Ht.test(n)) n.startsWith("repeating-") && (O = !1);
		else continue;
		let s = Gt(C, t) || "padding-box";
		(s === "content-box" || r === "content-box") && (D = !0), T.push({
			text: n,
			url: i,
			image: a,
			size: Gt(y, t) || "auto",
			x: Gt(b, t) || "0%",
			y: Gt(x, t) || "0%",
			repeat: Gt(S, t) || "repeat",
			origin: s,
			clip: r
		});
	}
	if (!T.length) return null;
	let k = o === 1 ? r : r / o, A = o === 1 ? i : i / o, j = o === 1 ? a[0] : a[0] / o, M = o === 1 ? a[1] : a[1] / o, N = o === 1 ? a[2] : a[2] / o, P = o === 1 ? a[3] : a[3] / o, F = D ? _(t.paddingTop) : 0, I = D ? _(t.paddingRight) : 0, L = D ? _(t.paddingBottom) : 0, R = D ? _(t.paddingLeft) : 0, z = bt(o, s);
	if (O) {
		let e = Math.max(k, A);
		e * z > Wt && (z = Wt / e);
	}
	k * A * z * z > Ut && (z = Math.sqrt(Ut / (k * A))), z = Math.min(z, 4096 / k, 4096 / A);
	let ee = D ? `${F},${I},${L},${R}` : "";
	return {
		key: `bg|${n}|${E}|${d}|${f}|${p}|${m}|${h}|${g}|${Math.round(k * 4)}|${Math.round(A * 4)}|${j},${M},${N},${P}|${ee}|${z.toFixed(3)}`,
		draw: () => {
			let e = Math.max(1, Math.ceil(k * z)), t = Math.max(1, Math.ceil(A * z));
			Kt ? (Kt.width = e, Kt.height = t) : (Kt = new OffscreenCanvas(e, t), qt = Kt.getContext("2d"));
			let n = Kt, r = qt;
			if (!r) return null;
			r.scale(z, z);
			for (let e = T.length - 1; e >= 0; --e) {
				let t = T[e];
				t && en(r, t, Xt(t.origin, k, A, j, M, N, P, F, I, L, R), Xt(t.clip, k, A, j, M, N, P, F, I, L, R), z);
			}
			return c(n);
		}
	};
}
function Qt(e, t) {
	let n = e.split(" ");
	if (n.length === 2) {
		let e = b(n[1] ?? "", t) ?? 0;
		return n[0] === "right" || n[0] === "bottom" ? t - e : e;
	}
	switch (e) {
		case "left":
		case "top": return 0;
		case "right":
		case "bottom": return t;
		case "center": return t / 2;
	}
	let r = /^calc\(\s*(-?[\d.]+)%\s*([+-])\s*(-?[\d.]+)px\s*\)$/.exec(e);
	return r ? Number(r[1]) / 100 * t + (r[2] === "-" ? -1 : 1) * Number(r[3]) : b(e, t) ?? 0;
}
function $t(e, t, n) {
	if (e === "cover" || e === "contain") {
		if (!n) return {
			width: t.width,
			height: t.height
		};
		let r = e === "cover" ? Math.max(t.width / n.width, t.height / n.height) : Math.min(t.width / n.width, t.height / n.height);
		return {
			width: n.width * r,
			height: n.height * r
		};
	}
	let [r = "auto", i = "auto"] = e.split(" "), a = r === "auto" ? null : b(r, t.width), o = i === "auto" ? null : b(i, t.height);
	return n ? a === null && o === null ? {
		width: n.width,
		height: n.height
	} : (a === null && (a = (o ?? 0) * n.width / n.height), o === null && (o = a * n.height / n.width), {
		width: a,
		height: o
	}) : {
		width: a ?? t.width,
		height: o ?? t.height
	};
}
function en(e, t, n, r, i) {
	if (r.width <= 0 || r.height <= 0) return;
	let a = t.image ? {
		width: t.image.naturalWidth || 1,
		height: t.image.naturalHeight || 1
	} : null, o = $t(t.size, n, a);
	if (!(o.width > 0 && o.height > 0)) return;
	let s = n.x + Qt(t.x, n.width - o.width), c = n.y + Qt(t.y, n.height - o.height), [l, u] = tn(t.repeat);
	if (e.save(), e.beginPath(), e.rect(r.x, r.y, r.width, r.height), e.clip(), !l && !u) {
		t.image ? e.drawImage(t.image, s, c, o.width, o.height) : (e.translate(s, c), bn(e, t.text, o.width, o.height)), e.restore();
		return;
	}
	let d = t.image, f = a?.width ?? 1, p = a?.height ?? 1;
	if (!d) {
		if (f = Math.max(1, Math.round(o.width * i)), p = Math.max(1, Math.round(o.height * i)), Q ? (Q.width = f, Q.height = p) : (Q = new OffscreenCanvas(f, p), Jt = Q.getContext("2d")), !Jt) {
			e.restore();
			return;
		}
		Jt.scale(f / o.width, p / o.height), bn(Jt, t.text, o.width, o.height), d = Q;
	}
	let m = e.createPattern(d, l && u ? "repeat" : l ? "repeat-x" : "repeat-y");
	m && (m.setTransform(new DOMMatrix().translateSelf(s, c).scaleSelf(o.width / f, o.height / p)), e.fillStyle = m, e.fillRect(r.x, r.y, r.width, r.height)), e.restore(), !t.image && Q && (Q.width = 0, Q.height = 0);
}
function tn(e) {
	switch (e) {
		case "no-repeat": return [!1, !1];
		case "repeat-x": return [!0, !1];
		case "repeat-y": return [!1, !0];
	}
	let [t = "repeat", n = t] = e.split(" ");
	return [t !== "no-repeat", n !== "no-repeat"];
}
var nn = /* @__PURE__ */ new Set([
	"to",
	"at",
	"from",
	"in",
	"circle",
	"ellipse",
	"closest-side",
	"closest-corner",
	"farthest-side",
	"farthest-corner"
]), rn = /^-?[\d.]+(?:e-?\d+)?(deg|rad|grad|turn|px|%)?$/i;
function an(e) {
	let t = /^(-?[\d.]+(?:e-?\d+)?)(deg|rad|grad|turn)?$/i.exec(e);
	if (!t) return null;
	let n = Number(t[1]);
	switch ((t[2] ?? "deg").toLowerCase()) {
		case "rad": return n;
		case "grad": return n * Math.PI / 200;
		case "turn": return n * Math.PI * 2;
		default: return n * Math.PI / 180;
	}
}
function on(e, t) {
	if (e.endsWith("%")) return Number.parseFloat(e) / 100;
	if (e.endsWith("px")) return t > 0 ? Number.parseFloat(e) / t : 0;
	let n = an(e);
	if (n !== null && /[a-z]$/i.test(e)) return n / (Math.PI * 2);
	let r = Number.parseFloat(e);
	return Number.isFinite(r) && r === 0 ? 0 : null;
}
function sn(e, t) {
	let r = [];
	for (let i of e) {
		let e = v(i, " "), a = [];
		for (; e.length > 1 && rn.test(e[e.length - 1] ?? "");) a.unshift(e.pop() ?? "");
		if (e.length === 1 && rn.test(e[0] ?? "")) continue;
		let o = n(e.join(" "));
		if (o) {
			a.length || r.push({
				color: o,
				pos: null
			});
			for (let e of a) r.push({
				color: o,
				pos: on(e, t)
			});
		}
	}
	return r;
}
function cn(e) {
	if (!e.length) return [];
	let t = e[0], n = e[e.length - 1];
	t && t.pos === null && (t.pos = 0), n && n.pos === null && (n.pos = 1);
	let r = -Infinity;
	for (let t of e) t.pos !== null && (t.pos = Math.max(t.pos, r), r = t.pos);
	let i = 0;
	for (let t = 1; t < e.length; t += 1) if (e[t]?.pos !== null) {
		let n = e[i]?.pos ?? 0, r = e[t]?.pos ?? n;
		for (let a = i + 1; a < t; a += 1) {
			let o = e[a];
			o && (o.pos = n + (r - n) * (a - i) / (t - i));
		}
		i = t;
	}
	return e.map((e) => ({
		color: e.color,
		pos: e.pos ?? 0
	}));
}
function ln(e, t, n) {
	let r = e[0]?.pos ?? 0, i = (e[e.length - 1]?.pos ?? 0) - r;
	if (!(i > 1e-6)) return e;
	let a = Math.floor((t - r) / i), o = Math.ceil((n - r) / i), s = [];
	for (let t = a; t <= o && s.length < 2048; t += 1) for (let n of e) s.push({
		color: n.color,
		pos: n.pos + t * i
	});
	return s;
}
var un = (e) => e <= .04045 ? e / 12.92 : ((e + .055) / 1.055) ** 2.4, dn = (e) => e <= .0031308 ? e * 12.92 : 1.055 * Math.max(0, e) ** (1 / 2.4) - .055;
function fn([e, t, n]) {
	let r = un(e), i = un(t), a = un(n), o = Math.cbrt(.4122214708 * r + .5363325363 * i + .0514459929 * a), s = Math.cbrt(.2119034982 * r + .6806995451 * i + .1073969566 * a), c = Math.cbrt(.0883024619 * r + .2817188376 * i + .6299787005 * a);
	return [
		.2104542553 * o + .793617785 * s - .0040720468 * c,
		1.9779984951 * o - 2.428592205 * s + .4505937099 * c,
		.0259040371 * o + .7827717662 * s - .808675766 * c
	];
}
function pn([e, t, n]) {
	let r = (e + .3963377774 * t + .2158037573 * n) ** 3, i = (e - .1055613458 * t - .0638541728 * n) ** 3, a = (e - .0894841775 * t - 1.291485548 * n) ** 3;
	return [
		dn(4.0767416621 * r - 3.3077115913 * i + .2309699292 * a),
		dn(-1.2684380046 * r + 2.6097574011 * i - .3413193965 * a),
		dn(-.0041960863 * r - .7034186147 * i + 1.707614701 * a)
	];
}
function mn(e, t, n) {
	let r = e[3], i = t[3], a = r + (i - r) * n;
	return a <= 0 ? [
		0,
		0,
		0,
		0
	] : [
		(e[0] * r + (t[0] * i - e[0] * r) * n) / a,
		(e[1] * r + (t[1] * i - e[1] * r) * n) / a,
		(e[2] * r + (t[2] * i - e[2] * r) * n) / a,
		a
	];
}
function hn(e, t, n, r, i) {
	let a = t + (r - t) * i;
	if (a <= 0) return [
		0,
		0,
		0,
		0
	];
	let [o, s, c] = pn([
		(e[0] * t + (n[0] * r - e[0] * t) * i) / a,
		(e[1] * t + (n[1] * r - e[1] * t) * i) / a,
		(e[2] * t + (n[2] * r - e[2] * t) * i) / a
	]);
	return [
		o,
		s,
		c,
		a
	];
}
var gn = 8, _n = (e, t) => e[0] === t[0] && e[1] === t[1] && e[2] === t[2] && e[3] === t[3];
function vn(t, n, r, i, a) {
	let o = i - r || 1, s = (e) => Math.min(1, Math.max(0, (e - r) / o));
	for (let o = 0; o < n.length; o += 1) {
		let c = n[o];
		if (!c) continue;
		t.addColorStop(s(c.pos), e(c.color));
		let l = n[o + 1];
		if (!l || l.pos <= c.pos || _n(c.color, l.color) || c.pos < r && l.pos < r || c.pos > i && l.pos > i) continue;
		let u = l.pos - c.pos;
		if (a) {
			let n = fn(c.color), r = fn(l.color), i = c.color[3], a = l.color[3];
			for (let o = 1; o < gn; o += 1) {
				let l = o / gn;
				t.addColorStop(s(c.pos + u * l), e(hn(n, i, r, a, l)));
			}
		} else for (let n = 1; n < gn; n += 1) {
			let r = n / gn;
			t.addColorStop(s(c.pos + u * r), e(mn(c.color, l.color, r)));
		}
	}
}
function yn(e) {
	let t = e.indexOf("in");
	if (t < 0) return !1;
	let n = e[t + 1] ?? "", r = t + 2;
	return e[r + 1] === "hue" && (r += 2), e.splice(t, r - t), n === "oklab" || n === "oklch";
}
function bn(e, t, n, r) {
	let i = Ht.exec(t);
	if (!i) return;
	let a = !!i[1], o = i[2], s = v(t.slice(i[0].length, t.lastIndexOf(")")), ","), c = v(s[0] ?? "", " "), l = nn.has(c[0] ?? "") || rn.test(c[0] ?? ""), u = l ? c : [], d = l ? s.slice(1) : s, f = yn(u);
	if (o === "linear") {
		let t = Math.PI;
		if (u[0] === "to") {
			let e = new Set(u.slice(1)), i = e.has("right") ? 1 : e.has("left") ? -1 : 0, a = e.has("bottom") ? 1 : e.has("top") ? -1 : 0;
			t = i && a ? Math.atan2(i * r, -(a * n)) : i > 0 ? Math.PI / 2 : i < 0 ? -Math.PI / 2 : a < 0 ? 0 : Math.PI;
		} else u[0] && (t = an(u[0]) ?? Math.PI);
		let i = Math.sin(t), o = Math.cos(t), s = Math.abs(n * i) + Math.abs(r * o), c = cn(sn(d, s));
		if (!c.length) return;
		a && (c = ln(c, 0, 1));
		let l = c[0]?.pos ?? 0, p = c[c.length - 1]?.pos ?? 1;
		p - l < 1e-6 && (p = l + 1e-6);
		let m = n / 2, h = r / 2, g = (e) => [m + i * s * (e - .5), h - o * s * (e - .5)], [_, v] = g(l), [y, b] = g(p), x = e.createLinearGradient(_, v, y, b);
		vn(x, c, l, p, f), e.fillStyle = x, e.fillRect(0, 0, n, r);
		return;
	}
	let p = u.indexOf("at"), m = n / 2, h = r / 2;
	if (p >= 0) {
		let [e = "center", t = "center"] = u.slice(p + 1);
		(e === "top" || e === "bottom" || t === "left" || t === "right") && ([e, t] = [t, e]), m = Qt(e, n), h = Qt(t, r);
	}
	let g = p >= 0 ? u.slice(0, p) : u;
	if (o === "conic") {
		let t = g.indexOf("from"), i = t >= 0 ? an(g[t + 1] ?? "0") ?? 0 : 0, o = cn(sn(d, 1));
		if (!o.length) return;
		a && (o = ln(o, 0, 1));
		let s = e.createConicGradient(i - Math.PI / 2, m, h);
		vn(s, o, 0, 1, f), e.fillStyle = s, e.fillRect(0, 0, n, r);
		return;
	}
	let _ = [], y = !1, x = !1, S = "farthest-corner";
	for (let e = 0; e < g.length; e += 1) {
		let t = g[e];
		t === "circle" ? y = !0 : t === "ellipse" ? x = !0 : t.startsWith("closest-") || t.startsWith("farthest-") ? S = t : rn.test(t) && _.push(t);
	}
	let C = y || !x && _.length === 1, w = Math.abs(m), T = Math.abs(n - m), E = Math.abs(h), D = Math.abs(r - h), O = Math.min(w, T), k = Math.min(E, D), A = Math.max(w, T), j = Math.max(E, D), M, N;
	if (_.length) M = b(_[0] ?? "0", n) ?? 0, N = C ? M : b(_[1] ?? _[0] ?? "0", r) ?? M;
	else {
		let e = S.endsWith("side"), t = S.startsWith("closest") ? O : A, n = S.startsWith("closest") ? k : j;
		C ? (M = N = e ? Math.min(t, n) : Math.hypot(t, n), e && S.startsWith("farthest") && (M = N = Math.max(t, n))) : e ? (M = t, N = n) : (M = t * Math.SQRT2, N = n * Math.SQRT2);
	}
	M = Math.max(M, .001), N = Math.max(N, .001);
	let P = cn(sn(d, M));
	if (!P.length) return;
	for (let e of P) e.pos = Math.max(0, e.pos);
	if (a) {
		let e = -m / M, t = (n - m) / M, i = -h / N, a = (r - h) / N;
		P = ln(P, 0, Math.max(Math.hypot(e, i), Math.hypot(e, a), Math.hypot(t, i), Math.hypot(t, a)));
	}
	let F = P[0]?.pos ?? 0, I = P[P.length - 1]?.pos ?? 1;
	I - F < 1e-6 && (I = F + 1e-6);
	let L = e.createRadialGradient(m, h, F * M, m, h, I * M);
	vn(L, P, F, I, f);
	let R = N / M;
	e.save(), e.translate(0, h), e.scale(1, R), e.translate(0, -h), e.fillStyle = L, e.fillRect(0, h - h / R, n, r / R), e.restore();
}
// src/capture/walk.ts
var xn = /* @__PURE__ */ new Set([
	"SCRIPT",
	"STYLE",
	"LINK",
	"META",
	"TITLE",
	"HEAD",
	"BASE",
	"NOSCRIPT",
	"TEMPLATE",
	"SOURCE",
	"TRACK",
	"PARAM",
	"AREA",
	"MAP",
	"DATALIST",
	"BR",
	"WBR",
	"AUDIO",
	"OPTION",
	"OPTGROUP"
]), Sn = /* @__PURE__ */ new Set([
	"checkbox",
	"radio",
	"range",
	"color",
	"file",
	"hidden",
	"image"
]), Cn = /* @__PURE__ */ new Set([
	"button",
	"submit",
	"reset"
]), wn = /* @__PURE__ */ new Set(/* @__PURE__ */ "DIV.SPAN.P.A.LI.UL.OL.SECTION.ARTICLE.HEADER.FOOTER.NAV.MAIN.ASIDE.H1.H2.H3.H4.H5.H6.BUTTON.LABEL.STRONG.EM.B.I.SMALL.FORM.TABLE.THEAD.TBODY.TFOOT.TR.TD.TH.FIGURE.FIGCAPTION.DL.DT.DD.PRE.CODE.BLOCKQUOTE.HR.BODY.HTML".split(".")), Tn = [
	.5,
	.5,
	.5,
	.18
], En = {
	scroller: 1,
	clip: 0
}, Dn = [], On = {
	x: 0,
	y: 0,
	width: 0,
	height: 0
}, kn = (e) => !!e && e !== "none", An = 1e7, jn = "data-lg-labels", Mn = "data-lg-ink", Nn = "data-lg-lifted", Pn = 1024, Fn = 512, In = 1, Ln = {
	key: "",
	bitmap: 0,
	state: "pending",
	width: 0,
	height: 0,
	refs: 0,
	waiting: /* @__PURE__ */ new Set(),
	owned: !0,
	keep: !1,
	meta: null,
	generation: 0
}, Rn = {
	...Ln,
	state: "failed",
	waiting: /* @__PURE__ */ new Set()
}, zn = 0, Bn = 1, Vn = 2, Hn = (e) => e === 0 ? zn : 4 + e * 2, Un = (e) => 3 + e * 2, Wn = (e) => e.nodeType === 1, Gn = (e) => e.nodeType === 3;
function Kn(e, t) {
	try {
		return e.matches(t);
	} catch {
		return !1;
	}
}
function qn(e, t) {
	if (e === t) return !0;
	if (e.owner !== t.owner || e.flow.scroller !== t.flow.scroller || e.flow.clip !== t.flow.clip || e.abs.scroller !== t.abs.scroller || e.abs.clip !== t.abs.clip || e.fixed.scroller !== t.fixed.scroller || e.fixed.clip !== t.fixed.clip || Math.abs(e.opacity - t.opacity) >= 1e-4 || Math.abs(e.zoom - t.zoom) >= 1e-4 || e.flexItem !== t.flexItem) return !1;
	if (e.decorations !== t.decorations) {
		if (e.decorations.length !== t.decorations.length) return !1;
		for (let n = 0; n < e.decorations.length; n += 1) {
			let r = e.decorations[n], i = t.decorations[n];
			if (r.underline !== i.underline || r.overline !== i.overline || r.lineThrough !== i.lineThrough || r.color !== i.color || r.thickness !== i.thickness || r.offset !== i.offset) return !1;
		}
	}
	return e.ellipsis === t.ellipsis || !!e.ellipsis && !!t.ellipsis && e.ellipsis.left === t.ellipsis.left && e.ellipsis.right === t.ellipsis.right;
}
function Jn(e) {
	let t = 1;
	for (let n = e.parentElement; n; n = n.parentElement) {
		let e = getComputedStyle(n);
		t *= F(e.transform, e.scale, e.zoom);
	}
	return t;
}
function Yn(e, t = Jn(e)) {
	let n = {
		scroller: 0,
		clip: 0
	};
	return {
		owner: 0,
		flow: n,
		abs: n,
		fixed: En,
		opacity: 1,
		zoom: t,
		decorations: Dn,
		ellipsis: null,
		flexItem: !1
	};
}
function Xn(e) {
	if (e.shadowRoot) return e.shadowRoot.childNodes;
	if (e instanceof HTMLSlotElement) {
		let t = e.assignedNodes({ flatten: !0 });
		return t.length ? t : e.childNodes;
	}
	return e.childNodes;
}
var Zn = class {
	root;
	frames;
	store;
	ledger;
	host;
	records = /* @__PURE__ */ new Map();
	labelHosts = /* @__PURE__ */ new Set();
	forms = /* @__PURE__ */ new Set();
	keys = /* @__PURE__ */ new WeakMap();
	textCache = /* @__PURE__ */ new Map();
	pendingText = /* @__PURE__ */ new Map();
	nextSheet = 1;
	nextKey = 1;
	range = document.createRange();
	lifted = [];
	snapshots = /* @__PURE__ */ new WeakMap();
	currentRadii = null;
	draftBase = {
		owner: 0,
		scroller: 0,
		clip: 0,
		opacity: 1
	};
	rootZoom = 1;
	dpr = 1;
	epoch = 0;
	constructor(e, t, n, r, i) {
		this.root = e, this.frames = t, this.store = n, this.ledger = r, this.host = i;
	}
	bumpEpoch() {
		this.epoch += 1, this.textCache.clear();
	}
	refreshCull() {
		let e = this.frames.scrollers.get(0), t = this.frames.scrollers.get(1);
		if (e) {
			let t = this.frames.chain(0), n = innerWidth, r = innerHeight;
			e.cull = z({
				x: t.x,
				y: t.y,
				width: n,
				height: r
			}, n, r);
		}
		t && (t.cull = z({
			x: 0,
			y: 0,
			width: innerWidth,
			height: innerHeight
		}, innerWidth / 4, innerHeight / 4));
	}
	liftTargets(e) {
		if (this.host.surfaces) for (let e of this.host.surfaces()) e.isConnected && !this.labelHosts.has(e) && this.host.surfaceOf(e)?.labelsInGlass && this.labelHosts.add(e);
		for (let t of this.labelHosts) if (!t.isConnected) this.labelHosts.delete(t);
		else for (let n = 0; n < e.length; n += 1) {
			let r = e[n];
			if (t.contains(r) || r.contains(t)) {
				this.lift(t);
				break;
			}
		}
	}
	begin(e, t) {
		this.dpr = devicePixelRatio || 1, this.frames.begin(), this.liftTargets(e);
		let n = this.frames.scrollers.get(0), r = this.frames.scrollers.get(1);
		if (t || n && !n.cull || r && !r.cull) {
			if (n && (t || !n.cull)) {
				let e = this.frames.chain(0), t = innerWidth, r = innerHeight;
				n.cull = z({
					x: e.x,
					y: e.y,
					width: t,
					height: r
				}, t, r);
			}
			r && (t || !r.cull) && (r.cull = z({
				x: 0,
				y: 0,
				width: innerWidth,
				height: innerHeight
			}, innerWidth / 4, innerHeight / 4));
		}
	}
	end() {
		this.pendingText.clear();
		for (let { host: e, attribute: t } of this.lifted) e.setAttribute(t, ""), e.removeAttribute(Nn);
		this.lifted = [];
	}
	flushText() {
		if (!this.pendingText.size) return;
		let e = [], t = [];
		for (let n of this.pendingText.values()) {
			let r = n.waiters, i = 0;
			for (let e = 0; e < r.length; e += 1) {
				let t = r[e];
				t.draft.res === Ln && (i !== e && (r[i] = t), i += 1);
			}
			r.length = i, i !== 0 && (n.layout.pixelWidth <= Pn && n.layout.pixelHeight <= Fn ? t.push(n) : e.push(n));
		}
		this.pendingText.clear(), t.length === 1 && e.push(t.pop());
		for (let t of e) {
			let e = jt(t.run, t.layout);
			if (!e) {
				this.discardPending(t);
				continue;
			}
			let n = this.store.putSync(t.cacheKey, e.image);
			n.meta = e.meta;
			let r = {
				x: 0,
				y: 0,
				width: n.width,
				height: n.height
			};
			for (let { draft: e } of t.waiters) e.res = n, e.source = r, this.ledger.adopt(e);
		}
		if (t.length) {
			t.sort((e, t) => t.layout.pixelHeight - e.layout.pixelHeight);
			let e = (e, t, n) => {
				if (!e.length) return;
				let r = Mt(e, t, n);
				if (!r) {
					for (let { group: t } of e) this.discardPending(t);
					return;
				}
				let i = this.store.putSync(`ts|${this.epoch}|${this.nextSheet++}`, r);
				for (let { group: t, x: n, y: r } of e) {
					let e = {
						x: n,
						y: r,
						width: t.layout.pixelWidth,
						height: t.layout.pixelHeight
					};
					this.textCache.set(t.cacheKey, {
						res: i,
						source: e,
						meta: t.layout.meta
					});
					for (let { draft: n } of t.waiters) n.res = i, n.source = e, this.ledger.adopt(n);
				}
			}, n = [], r = 0, i = 0, a = 0, o = 0;
			for (let s of t) {
				let t = s.layout.pixelWidth, c = s.layout.pixelHeight;
				r > 0 && r + t > Pn && (i += a + In, r = 0, a = 0), i + c > Fn && n.length > 0 && (e(n, o, i + a), n = [], r = 0, i = 0, a = 0, o = 0), n.push({
					group: s,
					run: s.run,
					layout: s.layout,
					x: r,
					y: i
				}), r += t + In, r - In > o && (o = r - In), c > a && (a = c);
			}
			if (n.length && e(n, o, i + a), this.textCache.size > 1024) for (let [e, t] of this.textCache) t.res.state !== "ready" && this.textCache.delete(e);
		}
	}
	discardPending(e) {
		for (let { draft: t, record: n } of e.waiters) {
			t.res = Rn;
			let e = n.drafts.indexOf(t);
			e >= 0 && n.drafts.splice(e, 1);
		}
		this.ledger.markStructural();
	}
	lift(e) {
		let t = e.hasAttribute(jn) ? jn : Mn;
		e.hasAttribute(t) && (e.setAttribute(Nn, ""), e.removeAttribute(t), this.lifted.push({
			host: e,
			attribute: t
		}));
	}
	key(e, t) {
		let n = this.keys.get(e);
		n || this.keys.set(e, n = []);
		let r = n[t];
		return r === void 0 && (r = this.nextKey++, n[t] = r), r;
	}
	cullOf(e) {
		return this.frames.scrollers.get(e)?.cull ?? null;
	}
	visible(e, t) {
		let n = this.cullOf(t.scroller);
		if (n && !L(e, n)) return !1;
		if (t.clip && this.frames.clipScroller(t.clip) === t.scroller) {
			let n = this.frames.clipRect(t.clip);
			if (n && !L(e, n)) return !1;
		}
		return !0;
	}
	walk(e, t, n, r) {
		let i = this.records.get(e), a = !i, o = i ? i.children : null, s = i?.state, c = i?.layered, l = i?.context, u = i?.z, d = i?.top, f = i ? i.drafts : null;
		i ? (this.retireOwn(i), i.parent = n, i.input = t) : (i = {
			kind: "element",
			el: e,
			parent: n,
			input: t,
			state: "hidden",
			rect: On,
			boxScroller: 0,
			drafts: [],
			children: [],
			layered: !1,
			context: !1,
			z: 0,
			top: !1,
			fixed: !1,
			scroller: 0,
			clip: 0,
			value: null
		}, this.records.set(e, i)), i.drafts = [], i.children = [], i.layered = !1, i.context = !1, i.z = 0, i.top = !1, i.fixed = !1, i.scroller = 0, i.clip = 0, i.value = null, this.fill(i, r);
		let p = a || s !== i.state || c !== i.layered || l !== i.context || u !== i.z || d !== i.top || !Qn(f, i.drafts) || !$n(o, i.children);
		if (o && o.length) {
			let e = i.children;
			if (e.length === 0) for (let e = 0; e < o.length; e += 1) {
				let t = o[e];
				(t.kind !== "element" || t.parent === i) && this.drop(t);
			}
			else if (!p) for (let e = 0; e < o.length; e += 1) {
				let t = o[e];
				t.kind === "text" && this.drop(t);
			}
			else if (e.length <= 8) for (let t = 0; t < o.length; t += 1) {
				let n = o[t];
				e.includes(n) || (n.kind !== "element" || n.parent === i) && this.drop(n);
			}
			else {
				let t = new Set(e);
				for (let e = 0; e < o.length; e += 1) {
					let n = o[e];
					t.has(n) || (n.kind !== "element" || n.parent === i) && this.drop(n);
				}
			}
		}
		return p && this.ledger.markStructural(), i;
	}
	reconcile(e) {
		if (e.state === "hidden") return;
		let t = e.el.getBoundingClientRect(), n = this.frames.normalise(t, e.boxScroller);
		if (e.state === "culled") {
			let t = this.cullOf(e.boxScroller);
			!t || L(n, t) ? this.walk(e.el, e.input, e.parent, !0) : e.rect = n;
		} else I(n, e.rect) || (Math.abs(n.width - e.rect.width) < .01 && Math.abs(n.height - e.rect.height) < .01 ? this.translate(e, n.x - e.rect.x, n.y - e.rect.y) : this.walk(e.el, e.input, e.parent, !1));
	}
	translate(e, t, n) {
		e.rect = ee(e.rect, t, n);
		for (let r of e.drafts) this.move(r, t, n);
		if (e.clip && this.frames.shiftClip(e.clip, t, n), e.scroller) {
			let r = this.frames.scrollers.get(e.scroller);
			r?.cull && (r.cull = ee(r.cull, t, n));
		}
		let r = !1, i = this.cullOf(e.boxScroller);
		for (let a of e.children) if (a.kind === "text") {
			for (let e of a.drafts) this.move(e, t, n);
			if (a.covered) {
				let e = a.covered.top + n, t = a.covered.bottom + n;
				a.covered = {
					top: e,
					bottom: t
				}, i && (e > i.y || t < i.y + i.height) && (r = !0);
			}
		} else if (a.top) continue;
		else if (a.fixed) this.reconcile(a);
		else if (a.state === "culled") {
			a.rect = ee(a.rect, t, n);
			let e = this.cullOf(a.boxScroller);
			(!e || L(a.rect, e)) && this.walk(a.el, a.input, a.parent, !0);
		} else this.translate(a, t, n);
		r && this.walk(e.el, e.input, e.parent, !1);
	}
	move(e, t, n) {
		e.rect = ee(e.rect, t, n), this.ledger.touch(e);
	}
	retireDraft(e) {
		if (e.kind === "bitmap") {
			if (e.res === Ln) {
				e.res = Rn;
				return;
			}
			if (e.res === Rn) return;
		}
		this.ledger.retire(e);
	}
	retireOwn(e) {
		for (let t of e.drafts) this.retireDraft(t);
		e.drafts = [], this.frames.scrollers.get(e.boxScroller)?.sticky.delete(e), this.forms.delete(e);
	}
	drop(e) {
		if (e.kind === "text") {
			for (let t of e.drafts) this.retireDraft(t);
			e.drafts = [];
		} else {
			this.records.get(e.el) === e && this.records.delete(e.el), this.retireOwn(e);
			for (let t of e.children) (t.kind !== "element" || t.parent === e) && this.drop(t);
			e.children = [];
		}
	}
	adopt(e, t) {
		t.drafts.push(e), (e.kind !== "bitmap" || e.res !== Ln) && this.ledger.adopt(e);
	}
	radiiFor(e, t, n) {
		return this.currentRadii ??= C(e, t.width / n, t.height / n, n);
	}
	fill(e, t) {
		let n = e.el, r = e.input;
		n === this.root && (this.rootZoom = r.zoom);
		let i = this.host.surfaceOf(n);
		i?.labelsInGlass && (this.labelHosts.add(n), this.lift(n));
		let a = getComputedStyle(n), o = a.display;
		if (o === "none") {
			e.state = "hidden", e.rect = On;
			return;
		}
		let s = a.position, c = n.tagName;
		e.top = c === "DIALOG" && Kn(n, ":modal") || n.hasAttribute("popover") && Kn(n, ":popover-open");
		let l = e.top ? En : s === "absolute" ? r.abs : s === "fixed" ? r.fixed : r.flow;
		e.boxScroller = l.scroller, e.fixed = s === "fixed" || e.top;
		let u = n.getBoundingClientRect(), d = this.frames.normalise(u, l.scroller);
		if (e.rect = d, u.width > 0 && u.height > 0 && !this.visible(d, l)) {
			e.state = "culled";
			return;
		}
		let f = a.visibility, p = a.opacity, h = p === "1" ? 1 : Number.parseFloat(p);
		if (f !== "visible" || a.contentVisibility === "hidden" || !(h > 0)) {
			e.state = "hidden";
			return;
		}
		e.state = "drawn";
		let g = a.transform, v = a.scale, y = r.zoom * F(g, v, a.zoom), b = s !== "static", x = null;
		if (b || r.flexItem) {
			let e = a.zIndex;
			e !== "auto" && (x = Number.parseInt(e, 10) || 0);
		}
		let S = g !== "none" || kn(v) || kn(a.rotate) || kn(a.translate), C = a.filter, E = a.contain, D = E !== "none" && /paint|strict|content|layout/.test(E);
		e.context = n === this.root || x !== null || s === "fixed" || s === "sticky" || h < 1 || S || C !== "none" || a.isolation === "isolate" || a.mixBlendMode !== "normal" || D, e.layered = n !== this.root && (b || e.context), e.z = x ?? 0, s === "sticky" && this.frames.scrollers.get(l.scroller)?.sticky.add(e);
		let O = r.opacity * h, k = this.draftBase;
		k.owner = r.owner, k.scroller = l.scroller, k.clip = l.clip, k.opacity = O;
		let A = a.borderTopWidth, j = a.borderRightWidth, M = a.borderBottomWidth, N = a.borderLeftWidth, P = A === "0px" && j === "0px" && M === "0px" && N === "0px" ? m : [
			_(A) * y,
			_(j) * y,
			_(M) * y,
			_(N) * y
		];
		this.currentRadii = null;
		let I = n === document.documentElement || n === document.body;
		if (!i?.body) {
			this.box(e, a, d, P, k, o, y, I);
			let t = a.backgroundImage;
			t !== "none" && !I && this.background(e, a, t, d, P, k, y);
		}
		let L = i ? i.id : r.owner;
		if (o === "list-item" && this.marker(e, a, d, P, {
			...k,
			owner: L
		}, y), this.content(e, a, c, d, P, k, y)) return;
		let R = l, B = a.overflowX, te = a.overflowY, V = o === "inline" ? r.ellipsis : null;
		if ((B !== "visible" || te !== "visible") && !I) {
			let t = T(d, P[0], P[1], P[2], P[3]), r = {
				x: B === "visible" ? t.x - An : t.x,
				y: te === "visible" ? t.y - An : t.y,
				width: B === "visible" ? t.width + An * 2 : t.width,
				height: te === "visible" ? t.height + An * 2 : t.height
			}, i = this.frames.ensureClip(n, l.clip, l.scroller, r, w(this.radiiFor(a, d, y), P[0], P[1], P[2], P[3]));
			e.clip = i;
			let o = B === "auto" || B === "scroll" || te === "auto" || te === "scroll", s = (B === "hidden" || te === "hidden") && (n.scrollTop !== 0 || n.scrollLeft !== 0 || !!this.frames.scrollerFor(n));
			if (o || s) {
				let r = this.frames.ensureScroller(n, l.scroller, y, i);
				e.scroller = r.id;
				let a = this.frames.chain(l.scroller), o = this.frames.chain(r.id), s = ee(t, o.x - a.x, o.y - a.y);
				r.cull = z(s, Math.max(s.width, 256), Math.max(s.height, 256)), R = {
					scroller: r.id,
					clip: i
				}, this.host.watch(n);
			} else if (R = {
				scroller: l.scroller,
				clip: i
			}, a.textOverflow === "ellipsis" && B !== "visible") {
				let e = T(t, _(a.paddingTop) * y, _(a.paddingRight) * y, _(a.paddingBottom) * y, _(a.paddingLeft) * y);
				V = {
					scroller: l.scroller,
					left: e.x,
					right: e.x + e.width
				};
			}
		}
		let H = n.shadowRoot;
		if (!H && n.childNodes.length === 0 && c !== "SLOT" && c !== "slot") return;
		let U = a.textDecorationLine, W = o.startsWith("inline-") || s === "absolute" || s === "fixed" ? Dn : r.decorations;
		if (U && U !== "none") {
			let e = a.textDecorationThickness, t = a.textUnderlineOffset, n = {
				underline: U.includes("underline"),
				overline: U.includes("overline"),
				lineThrough: U.includes("line-through"),
				color: a.textDecorationColor,
				thickness: e.endsWith("px") ? _(e) : 0,
				offset: t.endsWith("px") ? _(t) : 0
			};
			W = W.length ? [...W, n] : [n];
		}
		let ne = b || e.top ? R : r.abs, G = S || C !== "none" || D || e.top ? R : r.fixed, re = o.includes("flex") || o.includes("grid"), K = L === r.owner && R === r.flow && ne === r.abs && G === r.fixed && O === r.opacity && y === r.zoom && W === r.decorations && V === r.ellipsis && re === r.flexItem ? r : {
			owner: L,
			flow: R,
			abs: ne,
			fixed: G,
			opacity: O,
			zoom: y,
			decorations: W,
			ellipsis: V,
			flexItem: re
		};
		H && this.host.shadow(H), this.children(e, a, K, t);
	}
	children(e, t, n, r) {
		let i = Xn(e.el), a, o = 0;
		for (let s = 0; s < i.length; s += 1) {
			let c = i[s];
			if (!c) continue;
			if (Gn(c)) {
				if (!yt(c.data) || (a === void 0 && (a = Ze(t, n.decorations), a && (o = this.labelDpr(e.el, n.owner))), !a)) continue;
				e.children.push(this.text(c, a, n, o));
				continue;
			}
			if (!Wn(c) || xn.has(c.tagName) || c.hasAttribute("data-lg-ignore") || c.hasAttribute("data-lg-canvas")) continue;
			let l = this.records.get(c);
			!r && l && l.parent === e && qn(l.input, n) ? (this.reconcile(l), e.children.push(l)) : e.children.push(this.walk(c, n, e, !0));
		}
	}
	box(e, r, i, a, o, s, c, l) {
		let u = r.backgroundColor, d = u === "rgba(0, 0, 0, 0)" || u === "transparent" ? t : n(u) ?? t, f = t;
		if (a !== m) for (let e = 0; e < 4; e += 1) {
			if ((a[e] ?? 0) <= 0) continue;
			let i = e === 0 ? r.borderTopColor : e === 1 ? r.borderRightColor : e === 2 ? r.borderBottomColor : r.borderLeftColor;
			f = n(i) ?? t;
			break;
		}
		let g = f[3] > 0, _ = l ? h : j(r.boxShadow, c);
		if (d[3] <= 0 && !g && !_.length) return;
		let v = g ? a : m;
		if (l) {
			if (d[3] <= 0) return;
			this.adopt({
				kind: "box",
				key: this.key(e.el, zn),
				owner: o.owner,
				scroller: 1,
				clip: 0,
				opacity: o.opacity,
				order: NaN,
				rect: {
					x: 0,
					y: 0,
					width: innerWidth,
					height: innerHeight
				},
				radii: p,
				fill: d,
				border: m,
				borderColor: f,
				shadows: _
			}, e);
		} else {
			if (s === "inline") {
				let t = e.el.getClientRects();
				if (t.length > 1) {
					for (let n = 0; n < t.length; n += 1) {
						let i = t[n];
						if (!i || i.width <= 0 || i.height <= 0) continue;
						let a = this.frames.normalise(i, o.scroller);
						this.adopt({
							kind: "box",
							key: this.key(e.el, Hn(n)),
							owner: o.owner,
							scroller: o.scroller,
							clip: o.clip,
							opacity: o.opacity,
							order: NaN,
							rect: a,
							radii: C(r, a.width / c, a.height / c, c),
							fill: d,
							border: v,
							borderColor: f,
							shadows: _
						}, e);
					}
					return;
				}
			}
			i.width <= 0 || i.height <= 0 || this.adopt({
				kind: "box",
				key: this.key(e.el, zn),
				owner: o.owner,
				scroller: o.scroller,
				clip: o.clip,
				opacity: o.opacity,
				order: NaN,
				rect: i,
				radii: this.radiiFor(r, i, c),
				fill: d,
				border: v,
				borderColor: f,
				shadows: _
			}, e);
		}
	}
	background(e, t, n, r, i, a, o) {
		if (r.width <= 0 || r.height <= 0) return;
		let s = Zt(e.el, t, n, r.width, r.height, i, o, this.dpr, (e) => this.host.loaded(e));
		if (!s) return;
		let c = this.store.get(s.key);
		if (!c) {
			let e = s.draw();
			if (!e) return;
			c = this.store.putSync(s.key, e);
		}
		this.adopt(this.bitmap(this.key(e.el, Bn), a, r, this.radiiFor(t, r, o), c), e);
	}
	bitmap(e, t, n, r, i, a) {
		return {
			kind: "bitmap",
			key: e,
			...t,
			order: NaN,
			rect: n,
			radii: r,
			res: i,
			source: a ?? {
				x: 0,
				y: 0,
				width: i.width,
				height: i.height
			}
		};
	}
	text(e, t, n, r) {
		let i = n.flow, a = {
			kind: "text",
			node: e,
			drafts: [],
			covered: null,
			scroller: i.scroller
		}, o = this.range;
		o.selectNodeContents(e);
		let s = ct(o.getClientRects());
		if (!s.length) return a;
		let c = this.frames.chain(i.scroller), l = this.cullOf(i.scroller), u = i.clip && this.frames.clipScroller(i.clip) === i.scroller ? this.frames.clipRect(i.clip) : null, d = t.whiteSpace, f = d !== "pre" && d !== "pre-wrap" && d !== "break-spaces", p = {
			owner: n.owner,
			scroller: i.scroller,
			clip: i.clip,
			opacity: n.opacity
		}, m = e.data;
		if (s.length === 1) {
			let d = s[0], h = {
				x: d.left + c.x,
				y: d.top + c.y,
				width: d.right - d.left,
				height: d.bottom - d.top
			};
			if (l && !L(h, l) || u && !L(h, u)) return l && (a.covered = {
				top: l.y,
				bottom: l.y + l.height
			}), a;
			let g = gt(m, t, f && m.length > 0 && lt(m.charCodeAt(0)) && pt(o, e, 0), !0);
			if (!g) return a;
			let _ = n.ellipsis;
			if (_ && _.scroller === i.scroller) {
				if (t.direction === "ltr" && h.x + h.width > _.right + .5) {
					let e = Math.max(0, _.right - h.x);
					g = vt(g, t, e / n.zoom), h = {
						x: h.x,
						y: h.y,
						width: e,
						height: h.height
					};
				} else if (t.direction === "rtl" && h.x < _.left - .5) {
					let e = Math.max(0, h.x + h.width - _.left);
					g = vt(g, t, e / n.zoom), h = {
						x: _.left,
						y: h.y,
						width: e,
						height: h.height
					};
				}
			}
			let v = this.run(this.key(e, 0), g, t, h, n.zoom, p, !1, a, r);
			return v && this.adopt(v, a), a;
		}
		let h = [], g = [];
		for (let e = 0; e < s.length; e += 1) {
			let t = s[e];
			if (!t) continue;
			let n = {
				x: t.left + c.x,
				y: t.top + c.y,
				width: t.right - t.left,
				height: t.bottom - t.top
			};
			h.push(n), l && !L(n, l) || u && !L(n, u) || g.push(e);
		}
		if (g.length < s.length && l && (a.covered = {
			top: l.y,
			bottom: l.y + l.height
		}), !g.length) return a;
		let _ = dt(o, e, s, g, d);
		for (let c of g) {
			let l = _[c] ?? -1, u = _[c + 1] ?? -1, d = h[c];
			if (l < 0 || u <= l || !d) continue;
			let g = m.slice(l, u), v = gt(g, t, f && g.length > 0 && lt(g.charCodeAt(0)) && pt(o, e, l), c === s.length - 1);
			if (!v) continue;
			let y = n.ellipsis;
			if (y && y.scroller === i.scroller) {
				if (t.direction === "ltr" && d.x + d.width > y.right + .5) {
					let e = Math.max(0, y.right - d.x);
					v = vt(v, t, e / n.zoom), d = {
						...d,
						width: e
					};
				} else if (t.direction === "rtl" && d.x < y.left - .5) {
					let e = Math.max(0, d.x + d.width - y.left);
					v = vt(v, t, e / n.zoom), d = {
						...d,
						x: y.left,
						width: e
					};
				}
			}
			let b = t.justify && c < s.length - 1, x = this.run(this.key(e, c), v, t, d, n.zoom, p, b, a, r);
			x && this.adopt(x, a);
		}
		return a;
	}
	labelDpr(e, t) {
		return t && this.dpr < 2 && e?.closest("[data-lg-segmented]:not([data-lg-native-labels])") ? this.dpr * 2 : this.dpr;
	}
	run(e, t, n, r, i, a, o, s, c = this.dpr) {
		if (r.width <= 0 || r.height <= 0) return null;
		let l = {
			text: t,
			style: n,
			box: r,
			zoom: i,
			dpr: c,
			fill: o,
			subpixel: a.owner !== 0
		}, u = `${this.epoch}${Ct(l)}`, d = this.textCache.get(u);
		if (d) {
			if (d.res.state === "ready") return this.store.get(d.res.key), this.bitmap(e, a, zt(r, i, c, d.meta, d.source), p, d.res, d.source);
			this.textCache.delete(u);
		}
		let f = this.store.get(u);
		if (f?.meta) return this.bitmap(e, a, zt(r, i, c, f.meta, f), p, f);
		let m = kt(l);
		if (!m) return null;
		let h = {
			width: m.pixelWidth,
			height: m.pixelHeight
		}, g = this.bitmap(e, a, zt(r, i, c, m.meta, h), p, Ln, On), _ = this.pendingText.get(u);
		return _ || (_ = {
			cacheKey: u,
			run: l,
			layout: m,
			waiters: []
		}, this.pendingText.set(u, _)), _.waiters.push({
			draft: g,
			record: s
		}), g;
	}
	marker(e, r, i, a, o, s) {
		let c = r.listStyleType;
		if (c === "none") return;
		let l = Ze(getComputedStyle(e.el, "::marker"), []) ?? Ze(r, []);
		if (!l) return;
		let u = ot(l), d = i.y + a[0] + _(r.paddingTop) * s, f = (u.ascent + u.descent) * s, g = er(e.el);
		if (g) {
			this.range.selectNodeContents(g);
			let e = ct(this.range.getClientRects())[0];
			e && (d = e.top + this.frames.chain(o.scroller).y, f = e.bottom - e.top);
		}
		let v = r.listStylePosition === "inside", y = r.direction === "rtl", b = i.x + a[3] + _(r.paddingLeft) * s, x = i.x + i.width - a[1] - _(r.paddingRight) * s, S = this.key(e.el, Vn);
		if (c === "disc" || c === "circle" || c === "square") {
			let r = u.ascent, i = (r * 2 / 3 + 1) / 2, a = d + f * (r / (r + u.descent || 1)), g = l.size * .78, _ = i * s, C = y ? v ? x - _ : x + g * s : v ? b : b - (i + g) * s, w = a - r / 2 * s, T = n(l.color) ?? t, E = c === "circle", D = Math.max(1, i / 5) * s;
			this.adopt({
				kind: "box",
				key: S,
				...o,
				order: NaN,
				rect: {
					x: C,
					y: w,
					width: _,
					height: _
				},
				radii: c === "square" ? p : [
					_ / 2,
					_ / 2,
					_ / 2,
					_ / 2
				],
				fill: E ? t : T,
				border: E ? [
					D,
					D,
					D,
					D
				] : m,
				borderColor: E ? T : t,
				shadows: h
			}, e);
			return;
		}
		let C = ir(e.el, c);
		if (!C) return;
		let w = Z(C, l) * s, T = Z(" ", l) * s, E = y ? v ? x - w : x + T : v ? b : b - T - w, D = this.run(S, C, l, {
			x: E,
			y: d,
			width: w,
			height: f
		}, s, o, !1, e);
		D && this.adopt(D, e);
	}
	content(e, t, n, r, i, a, o) {
		let s = e.el;
		if (wn.has(n) && s instanceof HTMLElement) return !1;
		if (s instanceof HTMLImageElement) {
			let n = s.currentSrc || s.src;
			if (!n || !s.complete) return !0;
			let c = this.contentBox(t, r, i, o);
			return this.image(e, s, n, t, r, c, a, o), !0;
		}
		if (s instanceof SVGSVGElement) return this.svg(e, s, t, r, a, o), !0;
		if (s instanceof HTMLVideoElement || s instanceof HTMLCanvasElement) {
			let n = this.contentBox(t, r, i, o);
			return this.media(e, s, t, r, n, a, o), !0;
		}
		if (s instanceof HTMLInputElement || s instanceof HTMLTextAreaElement || s instanceof HTMLSelectElement) {
			let n = this.contentBox(t, r, i, o);
			return this.form(e, s, t, r, i, n, a, o), !0;
		}
		return n === "IFRAME" || n === "OBJECT" || n === "EMBED" || s instanceof SVGElement;
	}
	contentBox(e, t, n, r) {
		return T(t, n[0] + _(e.paddingTop) * r, n[1] + _(e.paddingRight) * r, n[2] + _(e.paddingBottom) * r, n[3] + _(e.paddingLeft) * r);
	}
	contentRadii(e, t, n, r) {
		return w(this.radiiFor(e, t, r), n.y - t.y, t.x + t.width - n.x - n.width, t.y + t.height - n.y - n.height, n.x - t.x);
	}
	placeholder(e, n, r, i) {
		this.host.tainted(), this.adopt({
			kind: "box",
			key: this.key(e.el, Un(0)),
			...i,
			order: NaN,
			rect: n,
			radii: r,
			fill: Tn,
			border: m,
			borderColor: t,
			shadows: h
		}, e);
	}
	image(e, t, n, r, i, a, o, s) {
		let c = we(t, a);
		if (t.naturalWidth === 0 && !c.vector) return;
		let l = be(r.objectFit, r.objectPosition, a, c, s);
		if (!l) return;
		let u = I(l.dest, a) ? this.contentRadii(r, i, a, s) : p, d = he(t, n) ? t : je(n, t, (e) => this.host.loaded(e));
		if (!d) {
			this.placeholder(e, l.dest, u, o);
			return;
		}
		let f = Se(c, l.object, this.dpr, c.vector), m = `img|${f.width}x${f.height}|${n}`, h = this.store.get(m), g = f.width;
		if (!h && !c.vector) {
			let e = this.rootZoom > 0 ? s / this.rootZoom : s;
			if (Math.abs(e - 1) > .01 && (h = this.store.findReadyImage(n, f.width, f.height, 2.5), !h && e < 1 && e >= .15)) {
				let t = Se(c, {
					width: Math.round(l.object.width / e * 2) / 2,
					height: Math.round(l.object.height / e * 2) / 2
				}, this.dpr, !1), r = `img|${t.width}x${t.height}|${n}`;
				g = t.width, h = this.store.get(r) ?? this.store.putAsync(r, () => Oe(d, t.width, t.height));
			}
		}
		h ??= this.store.putAsync(m, () => Oe(d, f.width, f.height));
		let _ = (h.state === "ready" ? h.width : g) / c.width, v = {
			x: l.source.x * _,
			y: l.source.y * _,
			width: l.source.width * _,
			height: l.source.height * _
		};
		this.adopt(this.bitmap(this.key(t, Un(0)), o, l.dest, u, h, v), e);
	}
	svg(e, t, n, r, i, a) {
		let o = r.width / a, s = r.height / a;
		if (!(o > 0 && s > 0)) return;
		let c = Math.min(bt(a, this.labelDpr(t, i.owner)), 4096 / o, 4096 / s), l = Math.max(1, Math.round(o * c)), u = Math.max(1, Math.round(s * c)), d = Ke(t, n, Math.round(o * 100) / 100, Math.round(s * 100) / 100), f = `svg|${l}x${u}|${d}`, m = this.store.get(f) ?? this.store.putAsync(f, () => qe(d, l, u)), h = {
			x: 0,
			y: 0,
			width: l,
			height: u
		};
		this.adopt(this.bitmap(this.key(t, Un(0)), i, r, p, m, h), e);
	}
	media(e, t, n, r, i, a, o) {
		let s = t instanceof HTMLVideoElement ? t : null, c = s ? {
			width: s.videoWidth,
			height: s.videoHeight
		} : {
			width: t.width,
			height: t.height
		};
		if (!(c.width > 0 && c.height > 0)) {
			s?.poster && this.poster(e, s, n, r, i, a, o);
			return;
		}
		let l = be(n.objectFit, n.objectPosition, i, c, o);
		if (!l) return;
		let u = I(l.dest, i) ? this.contentRadii(n, r, i, o) : p, d = this.key(t, Un(0)), f = Se(c, l.object, this.dpr, !1), m = this.host.sourceOf(t, f);
		if (m) {
			let t = m.state === "ready" ? m.width / c.width : 0, n = {
				x: l.source.x * t,
				y: l.source.y * t,
				width: l.source.width * t,
				height: l.source.height * t
			};
			this.adopt(this.bitmap(d, a, l.dest, u, m, n), e);
			return;
		}
		if (!(s ? ge(s) && s.readyState >= 2 : ve(t))) {
			s?.poster ? this.poster(e, s, n, r, i, a, o) : s && this.placeholder(e, l.dest, u, a);
			return;
		}
		let h = (this.snapshots.get(t) ?? 0) + 1;
		this.snapshots.set(t, h);
		let g = this.store.putAsync(`still|${d}|${h}`, () => Oe(t, f.width, f.height)), _ = f.width / c.width, v = {
			x: l.source.x * _,
			y: l.source.y * _,
			width: l.source.width * _,
			height: l.source.height * _
		};
		this.adopt(this.bitmap(d, a, l.dest, u, g, v), e);
	}
	poster(e, t, n, r, i, a, o) {
		let s = je(t.poster, t, (e) => this.host.loaded(e));
		if (!s) return;
		let c = {
			width: s.naturalWidth,
			height: s.naturalHeight
		}, l = be(n.objectFit, n.objectPosition, i, c, o);
		if (!l) return;
		let u = Se(c, l.object, this.dpr, !1), d = `img|${u.width}x${u.height}|${t.poster}`, f = this.store.get(d) ?? this.store.putAsync(d, () => Oe(s, u.width, u.height)), m = u.width / c.width, h = {
			x: l.source.x * m,
			y: l.source.y * m,
			width: l.source.width * m,
			height: l.source.height * m
		}, g = I(l.dest, i) ? this.contentRadii(n, r, i, o) : p;
		this.adopt(this.bitmap(this.key(t, Un(0)), a, l.dest, g, f, h), e);
	}
	form(e, t, n, r, i, a, o, s) {
		let c;
		if (t instanceof HTMLSelectElement) c = t.selectedOptions[0]?.text ?? "";
		else if (t instanceof HTMLInputElement) {
			if (Sn.has(t.type)) return;
			c = t.value, Cn.has(t.type) && !c ? c = t.type === "reset" ? "Reset" : t.type === "submit" ? "Submit" : "" : t.type === "password" && (c = "•".repeat(Ye(c)));
		} else c = t.value;
		e.value = t instanceof HTMLSelectElement ? `${t.selectedIndex}` : t.value, this.forms.add(e);
		let l = !c && !(t instanceof HTMLSelectElement) ? t.placeholder : "", u = c || l;
		if (!u) return;
		let d = Ze(l ? getComputedStyle(t, "::placeholder") : n, []);
		if (!d) return;
		let f = T(r, i[0], i[1], i[2], i[3]), p = this.frames.ensureClip(t, o.clip, o.scroller, f, w(this.radiiFor(n, r, s), i[0], i[1], i[2], i[3]));
		e.clip = p;
		let m = {
			...o,
			clip: p
		}, h = ot(d), g = (h.ascent + h.descent) * s, v = d.direction === "rtl", y = d.align, b = (n, r, i) => {
			let o = Z(n, d) * s, c = y === "center" ? a.x + (a.width - o) / 2 : y === "right" || y === "end" && !v || y === "start" && v ? a.x + a.width - o : a.x;
			c -= t.scrollLeft * s;
			let l = this.run(this.key(t, Un(i)), n, d, {
				x: c,
				y: r,
				width: o,
				height: g
			}, s, m, !1, e);
			l && this.adopt(l, e);
		}, x = Bt(u, d.transform);
		if (!(t instanceof HTMLTextAreaElement)) {
			b(x.replace(/[\r\n]+/g, " "), a.y + (a.height - g) / 2, 0);
			return;
		}
		let S = (n.lineHeight === "normal" ? d.size * 1.2 : _(n.lineHeight)) * s, C = ar(x, d, a.width / s), E = a.y - t.scrollTop * s + (S - g) / 2;
		for (let e = 0; e < C.length; e += 1) {
			let t = E + e * S;
			if (t > a.y + a.height) break;
			t + g < a.y || b(C[e] ?? "", t, e);
		}
	}
	recull(e, t) {
		let n = this.cullOf(t);
		if (!n) return;
		let r = z(n, n.width / 3, n.height / 3), i = (e) => {
			for (let a of e.children) if (a.kind !== "text") {
				if (a.boxScroller === t) {
					if (a.state === "culled" && L(a.rect, n)) {
						this.walk(a.el, a.input, a.parent, !0);
						continue;
					}
					if (a.state === "drawn" && a.rect.width > 0 && a.rect.height > 0 && !L(a.rect, r)) {
						this.release(a);
						continue;
					}
					if (a.state === "drawn" && this.partial(a, n)) {
						this.walk(a.el, a.input, a.parent, !1);
						continue;
					}
				}
				a.state === "drawn" && i(a);
			}
		};
		this.partial(e, n) && this.walk(e.el, e.input, e.parent, !1), i(e);
	}
	partial(e, t) {
		for (let n of e.children) if (n.kind === "text" && n.covered && (n.covered.top > t.y || n.covered.bottom < t.y + t.height)) return !0;
		return !1;
	}
	release(e) {
		for (let t of e.children) (t.kind !== "element" || t.parent === e) && this.drop(t);
		this.retireOwn(e), e.children = [], e.state = "culled", this.ledger.markStructural();
	}
};
function Qn(e, t) {
	if (e.length !== t.length) return !1;
	for (let n = 0; n < e.length; n += 1) if (e[n].key !== t[n].key) return !1;
	return !0;
}
function $n(e, t) {
	if (e.length !== t.length) return !1;
	for (let n = 0; n < e.length; n += 1) {
		let r = e[n], i = t[n];
		if (r.kind !== i.kind) return !1;
		if (r.kind === "element") {
			if (r !== i) return !1;
		} else if (i.kind === "text" && (r.node !== i.node || !Qn(r.drafts, i.drafts))) return !1;
	}
	return !0;
}
function er(e) {
	let t = document.createTreeWalker(e, NodeFilter.SHOW_TEXT, { acceptNode: (e) => yt(e.data) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP }).nextNode();
	return t instanceof Text ? t : null;
}
function tr(e, t) {
	let n = "", r = e;
	for (; r > 0;) --r, n = String.fromCharCode(97 + r % 26) + n, r = Math.floor(r / 26);
	return t ? n.toUpperCase() : n;
}
function nr(e, t) {
	if (e <= 0 || e >= 4e3) return `${e}`;
	let n = [
		[1e3, "m"],
		[900, "cm"],
		[500, "d"],
		[400, "cd"],
		[100, "c"],
		[90, "xc"],
		[50, "l"],
		[40, "xl"],
		[10, "x"],
		[9, "ix"],
		[5, "v"],
		[4, "iv"],
		[1, "i"]
	], r = "", i = e;
	for (let [e, t] of n) for (; i >= e;) r += t, i -= e;
	return t ? r.toUpperCase() : r;
}
function rr(e) {
	let t = e.parentElement;
	if (e instanceof HTMLLIElement && e.hasAttribute("value")) return e.value;
	if (!t) return 1;
	let n = [...t.children].filter((e) => e.tagName === "LI"), r = t instanceof HTMLOListElement && t.reversed, i = t instanceof HTMLOListElement && t.hasAttribute("start") ? t.start : r ? n.length : 1;
	for (let t of n) {
		if (t instanceof HTMLLIElement && t.hasAttribute("value") && (i = t.value), t === e) return i;
		i += r ? -1 : 1;
	}
	return i;
}
function ir(e, t) {
	switch (t) {
		case "disc": return "•";
		case "circle": return "◦";
		case "square": return "▪";
		case "disclosure-closed": return "▸";
		case "disclosure-open": return "▾";
	}
	if (t.startsWith("\"") || t.startsWith("'")) return t.slice(1, -1);
	let n = rr(e);
	switch (t) {
		case "decimal-leading-zero": return `${n < 10 && n >= 0 ? "0" : ""}${n}.`;
		case "lower-alpha":
		case "lower-latin": return `${tr(n, !1)}.`;
		case "upper-alpha":
		case "upper-latin": return `${tr(n, !0)}.`;
		case "lower-roman": return `${nr(n, !1)}.`;
		case "upper-roman": return `${nr(n, !0)}.`;
		default: return `${n}.`;
	}
}
function ar(e, t, n) {
	let r = [];
	for (let i of e.split(/\r?\n/)) {
		if (!i) {
			r.push("");
			continue;
		}
		let e = "";
		for (let a of i.split(/(?<=\s)/)) {
			let i = e + a;
			e && Z(i.trimEnd(), t) > n ? (r.push(e.trimEnd()), e = a) : e = i;
		}
		if (r.push(e.trimEnd()), r.length > 500) break;
	}
	return r;
}
// src/capture/index.ts
var or = (e) => e === "deep" ? 3 : e === "shallow" ? 2 : +(e === "transform"), sr = 100, cr = 1e3, lr = 3, ur = [
	"class",
	"style",
	"dir",
	"lang",
	"data-theme",
	"data-mode",
	"data-color-scheme"
];
function dr(e) {
	if (!(e instanceof SVGElement)) return null;
	let t = e instanceof SVGSVGElement ? e : e.ownerSVGElement;
	for (; t?.ownerSVGElement;) t = t.ownerSVGElement;
	return t;
}
var $ = (e) => {
	if (e.assignedSlot) return e.assignedSlot;
	if (e.parentElement) return e.parentElement;
	let t = e.parentNode;
	return t instanceof ShadowRoot ? t.host : null;
};
function fr(e, t, n) {
	let o = t.telemetry, s = n.backdrop, c = !1, l = !0, u = new te(), d = new f((e) => {
		p.ready(e), t.requestFrame();
	}), p = new se(d), m = new Me(d, () => t.requestFrame(), (e) => je(e)), h = /* @__PURE__ */ new Map(), g = /* @__PURE__ */ new Set(), _ = /* @__PURE__ */ new Set(), v = /* @__PURE__ */ new Set(), y = /* @__PURE__ */ new Set(), b = /* @__PURE__ */ new WeakSet(), x = /* @__PURE__ */ new WeakSet(), S = /* @__PURE__ */ new WeakSet(), C = new AbortController(), w = C.signal, T = new Zn(e, u, d, p, {
		surfaceOf: (e) => t.surfaceOf(e),
		surfaces: () => t.surfaces(),
		sourceOf: (e, t) => m.resourceOf(e, t),
		loaded: (e) => {
			E(e, "deep"), k();
		},
		shadow: (e) => {
			S.has(e) || (S.add(e), ne.observe(e, j), K(e, "scroll", fe));
		},
		watch: (e) => {
			b.has(e) || (b.add(e), re?.observe(e));
		},
		tainted: () => o.tick("page.capture.tainted")
	});
	function E(t, n) {
		if (c || !t) return null;
		let r = t.nodeType === 1 ? t : t instanceof ShadowRoot ? t.host : t.parentElement, i = n;
		for (; r && !T.records.has(r);) r = $(r), i = "shallow";
		return r ? (or(i) > or(h.get(r)) && h.set(r, i), r) : T.records.has(e) ? null : (h.set(e, "deep"), e);
	}
	let D = null, O = typeof requestIdleCallback == "function";
	function k() {
		c || D !== null || (D = O ? requestIdleCallback(ke, { timeout: 250 }) : window.setTimeout(ke, 50));
	}
	function A() {
		D !== null && (O ? cancelIdleCallback(D) : clearTimeout(D), D = null);
	}
	let j = {
		subtree: !0,
		childList: !0,
		attributes: !0,
		attributeOldValue: !0,
		characterData: !0
	}, M = (e) => e.nodeType === 1 ? e.hasAttribute("data-lg-canvas") || e.hasAttribute("data-lg-ignore") : e.nodeType === 8, N = /* @__PURE__ */ new WeakMap(), P = 0, F = /* @__PURE__ */ new WeakMap();
	function B(e) {
		let n = F.get(e);
		if (n?.generation === P) return n.value;
		let r = e.drafts.length === 0;
		for (let n of e.children) {
			if (!r) break;
			r = n.kind === "element" ? t.surfaceOf(n.el) ? n.drafts.length === 0 : B(n) : !1;
		}
		return n ? (n.generation = P, n.value = r) : F.set(e, {
			generation: P,
			value: r
		}), r;
	}
	let V = /* @__PURE__ */ new Set();
	function H() {
		for (let e of V) {
			let t = e.el;
			if (T.records.get(t) === e && e.state === "culled") {
				let n = u.scrollers.get(e.boxScroller)?.cull, r = t.getBoundingClientRect();
				if (n && r.width > 0 && r.height > 0) {
					let t = u.normalise(r, e.boxScroller);
					if (!L(t, n)) {
						e.rect = t;
						continue;
					}
				}
			}
			E(t, "deep") && k();
		}
		V.clear();
	}
	function U(e, t, n) {
		if (!(e instanceof HTMLElement)) return !1;
		let r = T.records.get(e);
		if (!r) return !1;
		if (n === "style" && r.state !== "hidden" && B(r) && i(t, e.getAttribute("style"))) {
			if (r.state === "culled") return V.add(r), !0;
			if (N.has(e)) return !0;
		}
		if (r.state !== "drawn" || !B(r)) return !1;
		let a = getComputedStyle(e), o = [
			a.display,
			a.visibility,
			a.opacity,
			a.backgroundColor,
			a.backgroundImage,
			a.borderTopWidth,
			a.borderRightWidth,
			a.borderBottomWidth,
			a.borderLeftWidth,
			a.borderTopColor,
			a.boxShadow,
			a.outlineStyle,
			a.filter,
			a.clipPath,
			a.overflow,
			a.zIndex,
			a.position,
			e.offsetWidth,
			e.offsetHeight
		].join("|"), s = N.get(e);
		return N.set(e, o), s === o;
	}
	let W = (e) => {
		for (let t = 0; t < e.length; t += 1) if (!M(e[t])) return !1;
		return !0;
	}, ne = new MutationObserver((e) => {
		let t = !1, n = e.length > 1 ? /* @__PURE__ */ new Map() : null, r = (e) => {
			let t = e.nodeType === 1 ? e : e.parentElement;
			if (!t) return !1;
			if (!n) return !!t.closest("[data-lg-ignore],[data-lg-canvas]");
			let r = n.get(t);
			if (r !== void 0) return r;
			let i = !!t.closest("[data-lg-ignore],[data-lg-canvas]");
			return n.set(t, i), i;
		};
		for (let n = 0; n < e.length; n += 1) {
			let o = e[n], s = o.target;
			if (!r(s)) {
				if (o.type === "attributes") {
					let e = o.attributeName ?? "";
					if (e.startsWith("data-lg-") || a(o) || (e === "style" || e === "class") && U(s, o.oldValue, e)) continue;
					let n = dr(s);
					n && We(n);
					let r = "deep";
					!n && e === "style" && s instanceof Element && T.records.get(s)?.state === "drawn" && i(o.oldValue, s.getAttribute("style")) && (r = "transform"), t = E(n ?? s, r) !== null || t;
				} else if (o.type === "characterData") {
					let e = dr(s.parentElement);
					e && We(e), t = E(e ?? s.parentElement, e ? "deep" : "shallow") !== null || t;
				} else {
					let e = o.addedNodes, n = o.removedNodes;
					if ((e.length || n.length) && W(e) && W(n)) continue;
					let r = dr(s);
					r && We(r), t = E(r ?? s, r ? "deep" : "shallow") !== null || t;
				}
			}
		}
		t && k();
	});
	ne.observe(e, j);
	let G = new MutationObserver(() => {
		E(e, "deep"), k();
	});
	for (let t of [document.documentElement, document.body]) t && !e.contains(t) && t !== e && G.observe(t, {
		attributes: !0,
		attributeFilter: ur
	});
	let re = typeof ResizeObserver < "u" ? new ResizeObserver((t) => {
		let n = !1;
		for (let r of t) x.has(r.target) ? n = E(r.target, r.target === e ? "deep" : "shallow") !== null || n : x.add(r.target);
		n && k();
	}) : null;
	b.add(e), re?.observe(e);
	let K = (e, t, n) => e.addEventListener(t, n, {
		capture: !0,
		passive: !0,
		signal: w
	}), q = (e) => {
		let t = e.composedPath()[0] ?? e.target;
		return t instanceof Element ? t : null;
	}, ie = (e) => !!e.closest("[data-lg-ignore]"), ae = (e) => {
		let t = q(e);
		t && !ie(t) && E(t, "deep") && k();
	};
	for (let t of [
		"load",
		"error",
		"input",
		"change",
		"toggle",
		"focusin",
		"focusout"
	]) K(e, t, ae);
	let oe = (e) => {
		e && !ie(e) && (v.add(e), t.requestFrame());
	}, ce = (e) => {
		if (!e || !v.delete(e)) return;
		let n = E(e, "deep");
		n && (_.add(n), k(), t.requestFrame());
	};
	K(e, "transitionrun", (e) => oe(q(e))), K(e, "animationstart", (e) => oe(q(e)));
	for (let t of [
		"transitionend",
		"transitioncancel",
		"animationend",
		"animationcancel"
	]) K(e, t, (e) => ce(q(e)));
	let J = /* @__PURE__ */ new WeakSet();
	function le() {
		let n = t.scriptedAnimations ? t.scriptedAnimations() : null;
		if (n === null && typeof e.getAnimations != "function") return;
		let i = n ?? e.getAnimations({ subtree: !0 });
		for (let t of i) {
			if (!r(t) || J.has(t) || t.playState !== "running") continue;
			let i = t.effect instanceof KeyframeEffect ? t.effect.target : null;
			if (n !== null && i && e !== document.body && !e.contains(i) || (J.add(t), !i || ie(i))) continue;
			oe(i);
			let a = () => ce(i);
			t.addEventListener("finish", a, {
				once: !0,
				signal: w
			}), t.addEventListener("cancel", a, {
				once: !0,
				signal: w
			}), t.addEventListener("remove", a, {
				once: !0,
				signal: w
			});
		}
	}
	let ue = (t) => {
		let n = q(t);
		if (!n || ie(n)) return;
		let r = t.relatedTarget, i = n;
		if (r instanceof Node) {
			let t = 0;
			for (let a = $(n); a && a !== e && !a.contains(r) && t < lr; a = $(a)) i = a, t += 1;
		}
		E(i, "deep") && k();
	};
	K(e, "pointerover", ue), K(e, "pointerout", ue);
	let Y = !1, de = (e) => {
		e.moved = !0, Y = !0;
		for (let t of e.sticky) y.add(t);
		t.onScrolled ? t.onScrolled() : t.requestFrame();
	}, fe = (e) => {
		let n = e.target;
		if (n === document || n === document.documentElement || n === document.body || !(n instanceof Element) || ie(n)) return;
		let r = u.scrollerFor(n);
		r ? de(r) : T.records.has(n) && E(n, "deep") && (g.add(n), t.onScrolled ? t.onScrolled() : t.requestFrame());
	};
	K(e, "scroll", fe), window.addEventListener("scroll", () => {
		let e = u.scrollers.get(0);
		e && de(e);
	}, {
		passive: !0,
		signal: w
	}), window.visualViewport?.addEventListener("scroll", () => t.requestFrame(), {
		passive: !0,
		signal: w
	}), window.visualViewport?.addEventListener("resize", () => t.requestFrame(), {
		passive: !0,
		signal: w
	}), window.addEventListener("resize", () => {
		E(e, "deep"), k();
	}, {
		passive: !0,
		signal: w
	}), document.addEventListener?.("visibilitychange", () => {
		c || document.visibilityState !== "hidden" || (d.trim(0, 0), X());
	}, {
		passive: !0,
		signal: w
	});
	let pe = () => {
		typeof matchMedia == "function" && matchMedia(`(resolution: ${devicePixelRatio}dppx)`)?.addEventListener?.("change", () => {
			T.bumpEpoch(), E(e, "deep"), g.add(e), t.requestFrame(), pe();
		}, {
			once: !0,
			signal: w
		});
	};
	pe(), document.fonts?.addEventListener("loadingdone", () => {
		T.bumpEpoch(), st(), E(e, "deep"), k();
	}, { signal: w });
	let me = null;
	function he() {
		if (me) return me;
		me = [];
		let e = {
			x: 0,
			y: 0,
			width: innerWidth,
			height: innerHeight
		};
		for (let n of t.surfaces()) {
			if (!n.isConnected) continue;
			let r = t.surfaceOf(n);
			if (!r) continue;
			let i = t.surfaceRect?.(n), a;
			if (i) {
				if (i.width <= 0 || i.height <= 0) continue;
				a = z(i, sr, sr);
			} else {
				let e = n.getBoundingClientRect();
				if (e.width <= 0 || e.height <= 0) continue;
				a = z({
					x: e.left,
					y: e.top,
					width: e.width,
					height: e.height
				}, sr, sr);
			}
			me.push({
				id: r.id,
				labelsInGlass: r.labelsInGlass,
				rank: r.rank,
				rect: a,
				onScreen: L(a, e)
			});
		}
		return me;
	}
	function ge(e) {
		let n = T.records.get(e);
		for (let t = e; !n && t; t = $(t)) n = T.records.get(t);
		if (!n) return !1;
		let r = t.surfaceOf(n.el), i = r ? r.id : n.input.owner, a = he(), o;
		if (i !== 0) {
			if (r?.labelsInGlass) return !0;
			for (let e = 0; e < a.length; e += 1) {
				let t = a[e];
				if (t.id === i) {
					if (t.labelsInGlass) return !0;
					o = t.rank;
					break;
				}
			}
		}
		if (a.length === 0) return !1;
		let s = n.rect, c = n.boxScroller;
		for (let e = n.parent; (s.width <= 0 || s.height <= 0) && e; e = e.parent) s = e.rect, c = e.boxScroller;
		let l = u.chain(c), d = s.x - l.x, f = s.y - l.y, p = d + s.width, m = f + s.height;
		if (i === 0) {
			for (let e = 0; e < a.length; e += 1) {
				let t = a[e];
				if (!t.onScreen) continue;
				let n = t.rect;
				if (n.x < p && d < n.x + n.width && n.y < m && f < n.y + n.height) return !0;
			}
			return !1;
		}
		for (let e = 0; e < a.length; e += 1) {
			let t = a[e];
			if (!t.onScreen || t.id === i || o !== void 0 && t.rank !== void 0 && t.rank <= o) continue;
			let n = t.rect;
			if (n.x < p && d < n.x + n.width && n.y < m && f < n.y + n.height) return !0;
		}
		return !1;
	}
	let _e = (e) => {
		let t = 0;
		for (let n = $(e); n; n = $(n)) t += 1;
		return t;
	};
	function ve(e) {
		let t = u.chain(e.id);
		if (e.id === 0) return {
			x: t.x,
			y: t.y,
			width: innerWidth,
			height: innerHeight
		};
		let n = u.clipRect(e.clip);
		if (!n) return null;
		let r = u.chain(e.parent);
		return ee(n, t.x - r.x, t.y - r.y);
	}
	function ye(e) {
		let t = ve(e);
		if (!t || !e.cull) return 0;
		let n = Math.max(t.width, 256), r = Math.max(t.height, 256);
		return R(z(e.cull, -n * .5, -r * .5), t) ? +!R(z(e.cull, -n * .85, -r * .85), t) : 2;
	}
	function be(t) {
		let n = ve(t), r = t.id === 0 ? T.records.get(e) : t.el ? T.records.get(t.el) : void 0;
		n && r && (t.cull = z(n, Math.max(n.width, 256), Math.max(n.height, 256)), T.recull(r, t.id));
	}
	let xe = 1, Se = NaN;
	function Ce() {
		let { width: t } = e.getBoundingClientRect();
		if (t === Se) return !1;
		Se = t;
		let n = xe;
		return xe = Jn(e), Math.abs(xe - n) > .001;
	}
	function we(t, n, r) {
		o.time("page.capture", () => {
			let i = !T.records.has(e), a = i, o = [];
			for (let n = 0; n < t.length; n += 1) {
				let r = t[n];
				o.push(r[0]), r[0] === e && r[1] === "deep" && (a = !0);
			}
			for (let t = 0; t < n.length; t += 1) o.push(n[t].el ?? e);
			for (let e = 0; e < r.length; e += 1) o.push(r[e].el);
			T.begin(o, a);
			try {
				let o = Ce(), s = o || i;
				if (o && !a && (T.liftTargets([e]), T.refreshCull()), s) T.walk(e, Yn(e, xe), null, !0);
				else if (t.length === 1) {
					let [e, n] = t[0], r = T.records.get(e);
					if (r) {
						let t = r.rect;
						if (T.walk(e, r.input, r.parent, n === "deep"), n !== "transform" && r.parent && !I(t, r.rect)) for (let e = r.parent; e && T.records.get(e.el) === e; e = e.parent) {
							let t = e.rect;
							if (T.walk(e.el, e.input, e.parent, !1), I(t, e.rect)) break;
						}
					}
				} else if (t.length > 1) {
					let e = t.map(([e, t]) => ({
						element: e,
						mode: t,
						depth: _e(e)
					}));
					e.sort((e, t) => e.depth - t.depth);
					let n = /* @__PURE__ */ new Set(), r = /* @__PURE__ */ new Set();
					for (let { element: t, mode: i } of e) {
						let e = !1;
						for (let r = $(t); r && !e; r = $(r)) e = n.has(r);
						if (e) continue;
						let a = T.records.get(t);
						if (!a) continue;
						let o = a.rect;
						T.walk(t, a.input, a.parent, i === "deep"), i === "deep" && n.add(t), i !== "transform" && a.parent && !I(o, a.rect) && r.add(a.parent);
					}
					if (r.size) {
						let e = [...r].map((e) => ({
							record: e,
							depth: _e(e.el)
						}));
						e.length > 1 && e.sort((e, t) => t.depth - e.depth);
						let t = /* @__PURE__ */ new Set();
						for (let { record: n } of e) for (let e = n; e && !t.has(e) && (t.add(e), T.records.get(e.el) === e); e = e.parent) {
							let t = e.rect;
							if (T.walk(e.el, e.input, e.parent, !1), I(t, e.rect)) break;
						}
					}
				}
				for (let e of r) T.records.get(e.el) === e && e.state !== "hidden" && T.reconcile(e);
				for (let e of n) be(e);
				T.flushText(), p.commit(T.records.get(e) ?? null);
			} finally {
				T.end(), P += 1;
			}
		});
	}
	function X() {
		if (!T.records.has(e) || !l && !p.pending && !d.hasPending() && !u.hasChanges()) return !1;
		let { upsert: n, remove: r } = p.take(), { bitmaps: i, transfer: a, releases: c } = d.take(), { scrollers: f, clips: m } = u.take(l);
		if (!l && !n.length && !r.length && !i.length && !c.length && !f.length && !m.length) return !1;
		let h = {
			reset: l,
			scrollers: f,
			clips: m,
			upsert: n,
			remove: r,
			bitmaps: i,
			releaseBitmaps: c,
			backdrop: s
		};
		return l = !1, o.tick("page.capture.items", n.length), t.send(h, a), !0;
	}
	let Te = -Infinity, Ee = [], De = [], Oe = [];
	function ke() {
		if (D = null, c) return;
		if (T.records.has(e) && t.busy?.()) {
			let e = performance.now();
			if (Te === -Infinity && (Te = e), e - Te < cr) {
				k();
				return;
			}
		}
		Te = -Infinity, me = null, u.begin(), V.size && H();
		let n = h.size ? [...h] : Ee;
		h.clear(), g.clear(), _.clear();
		let r = null;
		if (Y) {
			Y = !1;
			for (let e of u.scrollers.values()) e.moved && (e.moved = !1, ye(e) > 0 && (r ??= []).push(e));
		}
		let i = Oe;
		y.size && (i = [...y], y.clear()), (n.length || r || i.length) && we(n, r ?? De, i), u.prune(), X() && t.requestFrame();
	}
	function Ae() {
		if (c) return;
		if (me = null, u.begin(), V.size && H(), T.forms.size) for (let e of T.forms) {
			let t = e.el;
			!t.isConnected || T.records.get(t) !== e ? T.forms.delete(e) : (t instanceof HTMLSelectElement ? `${t.selectedIndex}` : t.value) !== e.value && E(t, "deep") && (ge(t) && g.add(t), k());
		}
		le();
		let n = !1;
		if (v.size) for (let e of v) {
			if (!e.isConnected) {
				v.delete(e);
				continue;
			}
			if (!ge(e)) continue;
			let t = E(e, "deep");
			t && (g.add(t), n = !0);
		}
		let r = null;
		if (h.size) {
			let t = !T.records.has(e);
			for (let [n, i] of h) (n === e && t || g.has(n) || ge(n)) && (r ??= []).push([n, i]);
			if (r) for (let e = 0; e < r.length; e += 1) {
				let t = r[e][0];
				h.delete(t), g.delete(t);
			}
		}
		_.clear();
		let i = null, a = !1;
		if (Y) {
			let e = !1;
			for (let t of u.scrollers.values()) {
				if (!t.moved) continue;
				let n = ye(t);
				n === 2 ? (t.moved = !1, (i ??= []).push(t)) : n === 1 ? (a = !0, e = !0) : t.moved = !1;
			}
			Y = e;
		}
		let o = Oe;
		y.size && (o = [...y], y.clear()), (r || i || o.length) && we(r ?? Ee, i ?? De, o), (a || h.size) && k(), X(), n && t.requestFrame();
	}
	function je(n) {
		if (c) return;
		P += 1;
		let r = E(n ?? e, "deep");
		r && g.add(r), k(), t.requestFrame();
	}
	return h.set(e, "deep"), g.add(e), k(), {
		scrollDeltas: () => u.deltas(),
		scrolledFrom: (e) => u.movedFrom(e),
		invalidate: je,
		flush: Ae,
		addSource: (e) => m.add(e),
		scrollerOf: (e) => u.scrollerFor(e)?.id ?? null,
		settled(t) {
			if (t === void 0) return T.records.has(e) && g.size === 0 && _.size === 0 && !d.busy;
			if (d.busy) {
				for (let e of p.live.values()) if (e.owner === t && e.kind === "bitmap" && !e.res.owned && e.res.state === "pending") return !1;
			}
			return !0;
		},
		destroy() {
			c || (c = !0, A(), C.abort(), ne.disconnect(), G.disconnect(), re?.disconnect(), m.dispose(), d.dispose(), h.clear(), g.clear(), _.clear(), v.clear(), y.clear(), V.clear());
		}
	};
}
export { fr as createCapture };
