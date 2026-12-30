import { $ as e, C as t, D as n, E as r, F as i, G as a, I as o, J as s, K as c, L as l, N as u, Q as d, R as f, S as p, U as m, V as h, W as g, X as _, Y as v, Z as y, b, ct as x, et as S, ft as C, h as w, it as T, j as E, lt as D, m as O, nt as k, q as A, st as j, tt as M, v as N, w as ee, x as te, y as P } from "./styles-eMZVV-GM.js";
// \0rolldown/runtime.js
var F = Object.defineProperty, ne = (e, t) => {
	let n = {};
	for (var r in e) F(n, r, {
		get: e[r],
		enumerable: !0
	});
	return t || F(n, Symbol.toStringTag, { value: "Module" }), n;
}, re = [
	0,
	0,
	0,
	0
], I = /* @__PURE__ */ new Map(), ie = 4096, ae = /^rgba?\(\s*([-+\d.e]+%?)[\s,]+([-+\d.e]+%?)[\s,]+([-+\d.e]+%?)(?:\s*[,/]\s*([-+\d.e]+%?))?\s*\)$/i, L = /^#([\da-f]{3,8})$/i, oe = /^color\(srgb\s+([-+\d.e]+%?)\s+([-+\d.e]+%?)\s+([-+\d.e]+%?)(?:\s*\/\s*([-+\d.e]+%?))?\s*\)$/i, se = /^hsla?\(\s*([-+\d.e]+(?:deg|rad|grad|turn)?)[\s,]+([-+\d.e]+%?)[\s,]+([-+\d.e]+%?)(?:\s*[,/]\s*([-+\d.e]+%?))?\s*\)$/i, ce = /^oklab\(\s*([-+\d.e]+%?)\s+([-+\d.e]+%?)\s+([-+\d.e]+%?)(?:\s*\/\s*([-+\d.e]+%?))?\s*\)$/i, le = /^oklch\(\s*([-+\d.e]+%?)\s+([-+\d.e]+%?)\s+([-+\d.e]+(?:deg|rad|grad|turn)?)(?:\s*\/\s*([-+\d.e]+%?))?\s*\)$/i, ue = /^(.*\S)\s+([-+\d.e]+)%$/, de = /^([-+\d.e]+)%\s+(\S.*)$/, fe = /* @__PURE__ */ new Map([
	["transparent", re],
	["black", [
		0,
		0,
		0,
		1
	]],
	["white", [
		1,
		1,
		1,
		1
	]],
	["red", [
		1,
		0,
		0,
		1
	]],
	["green", [
		0,
		128 / 255,
		0,
		1
	]],
	["blue", [
		0,
		0,
		1,
		1
	]],
	["gray", [
		128 / 255,
		128 / 255,
		128 / 255,
		1
	]],
	["grey", [
		128 / 255,
		128 / 255,
		128 / 255,
		1
	]],
	["silver", [
		192 / 255,
		192 / 255,
		192 / 255,
		1
	]],
	["navy", [
		0,
		0,
		128 / 255,
		1
	]],
	["maroon", [
		128 / 255,
		0,
		0,
		1
	]],
	["purple", [
		128 / 255,
		0,
		128 / 255,
		1
	]],
	["fuchsia", [
		1,
		0,
		1,
		1
	]],
	["magenta", [
		1,
		0,
		1,
		1
	]],
	["lime", [
		0,
		1,
		0,
		1
	]],
	["olive", [
		128 / 255,
		128 / 255,
		0,
		1
	]],
	["yellow", [
		1,
		1,
		0,
		1
	]],
	["teal", [
		0,
		128 / 255,
		128 / 255,
		1
	]],
	["aqua", [
		0,
		1,
		1,
		1
	]],
	["cyan", [
		0,
		1,
		1,
		1
	]],
	["orange", [
		1,
		165 / 255,
		0,
		1
	]],
	["rebeccapurple", [
		102 / 255,
		51 / 255,
		153 / 255,
		1
	]]
]), R = (e) => e <= 0 ? 0 : e >= 1 ? 1 : e, pe = (e) => e <= .04045 ? e / 12.92 : ((e + .055) / 1.055) ** 2.4, z = (e) => e <= .0031308 ? e * 12.92 : 1.055 * Math.max(0, e) ** (1 / 2.4) - .055;
function B(e) {
	let t = e.toLowerCase(), n = Number.parseFloat(t);
	return t.endsWith("turn") ? n * 360 : t.endsWith("grad") ? n * .9 : t.endsWith("rad") ? n * 180 / Math.PI : n;
}
function V(e, t, n, r) {
	if (!Number.isFinite(e) || !Number.isFinite(t) || !Number.isFinite(n) || !Number.isFinite(r)) return;
	let i = R(e), a = i + .3963377774 * t + .2158037573 * n, o = i - .1055613458 * t - .0638541728 * n, s = i - .0894841775 * t - 1.291485548 * n, c = a * a * a, l = o * o * o, u = s * s * s, d = 4.0767416621 * c - 3.3077115913 * l + .2309699292 * u, f = -1.2684380046 * c + 2.6097574011 * l - .3413193965 * u, p = -.0041960863 * c - .7034186147 * l + 1.707614701 * u;
	if (!(d < -1e-5 || d > 1 + 1e-5 || f < -1e-5 || f > 1 + 1e-5 || p < -1e-5 || p > 1 + 1e-5)) return [
		R(z(d)),
		R(z(f)),
		R(z(p)),
		R(r)
	];
}
function me(e) {
	let t = pe(e[0]), n = pe(e[1]), r = pe(e[2]), i = Math.cbrt(.4122214708 * t + .5363325363 * n + .0514459929 * r), a = Math.cbrt(.2119034982 * t + .6806995451 * n + .1073969566 * r), o = Math.cbrt(.0883024619 * t + .2817188376 * n + .6299787005 * r);
	return [
		.2104542553 * i + .793617785 * a - .0040720468 * o,
		1.9779984951 * i - 2.428592205 * a + .4505937099 * o,
		.0259040371 * i + .7827717662 * a - .808675766 * o
	];
}
function H(e) {
	if (!e.endsWith(")")) return;
	let t = e.indexOf("(");
	if (t < 0) return;
	let n = e.slice(t + 1, -1), r = 0, i = -1, a = -1;
	for (let e = 0; e < n.length; e += 1) {
		let t = n.charCodeAt(e);
		if (t === 40) r += 1;
		else if (t === 41) --r;
		else if (t === 44 && r === 0) {
			if (i < 0) i = e;
			else if (a < 0) a = e;
			else return;
		}
	}
	if (i < 0 || a < 0) return;
	let o = n.slice(0, i).trim().toLowerCase().replace(/\s+/g, " ");
	if (o !== "in srgb" && o !== "in oklab") return;
	let s = (e) => {
		let t = e.trim(), n = ue.exec(t);
		if (n) {
			let e = q(n[1].trim()), t = Number.parseFloat(n[2]) / 100;
			return !e || !Number.isFinite(t) || t < 0 || t > 1 ? void 0 : {
				color: e,
				pct: t
			};
		}
		let r = de.exec(t);
		if (r) {
			let e = Number.parseFloat(r[1]) / 100, t = q(r[2].trim());
			return !t || !Number.isFinite(e) || e < 0 || e > 1 ? void 0 : {
				color: t,
				pct: e
			};
		}
		let i = q(t);
		return i ? {
			color: i,
			pct: null
		} : void 0;
	}, c = s(n.slice(i + 1, a)), l = s(n.slice(a + 1));
	if (!c || !l) return;
	let u = c.pct, d = l.pct;
	u === null && d === null ? (u = .5, d = .5) : u === null ? u = 1 - d : d === null && (d = 1 - u);
	let f = u + d;
	if (f <= 0) return;
	let p = f < 1 ? f : 1, m = u / f, h = d / f, g = c.color, _ = l.color, v = g[3], y = _[3], b = v * m + y * h;
	if (b <= 0) return re;
	let x = R(b * p);
	if (o === "in srgb") return [
		R((g[0] * v * m + _[0] * y * h) / b),
		R((g[1] * v * m + _[1] * y * h) / b),
		R((g[2] * v * m + _[2] * y * h) / b),
		x
	];
	let S = me(g), C = me(_);
	return V((S[0] * v * m + C[0] * y * h) / b, (S[1] * v * m + C[1] * y * h) / b, (S[2] * v * m + C[2] * y * h) / b, x);
}
var he = (e) => e.endsWith("%") ? Number.parseFloat(e) / 100 : Number.parseFloat(e) / 255, U = (e) => e === void 0 ? 1 : e.endsWith("%") ? Number.parseFloat(e) / 100 : Number.parseFloat(e);
function W(e) {
	return e >= 48 && e <= 57 ? e - 48 : e >= 65 && e <= 70 ? e - 55 : e - 87;
}
function G(e) {
	let t = e.length;
	if (t === 3 || t === 4) {
		let n = W(e.charCodeAt(0)), r = W(e.charCodeAt(1)), i = W(e.charCodeAt(2)), a = t === 4 ? W(e.charCodeAt(3)) * 17 / 255 : 1;
		return [
			n * 17 / 255,
			r * 17 / 255,
			i * 17 / 255,
			a
		];
	}
	if (t === 6 || t === 8) {
		let n = W(e.charCodeAt(0)) << 4 | W(e.charCodeAt(1)), r = W(e.charCodeAt(2)) << 4 | W(e.charCodeAt(3)), i = W(e.charCodeAt(4)) << 4 | W(e.charCodeAt(5)), a = t === 8 ? (W(e.charCodeAt(6)) << 4 | W(e.charCodeAt(7))) / 255 : 1;
		return [
			n / 255,
			r / 255,
			i / 255,
			a
		];
	}
	return null;
}
function K(e, t, n, r) {
	return Number.isFinite(e) && Number.isFinite(t) && Number.isFinite(n) && Number.isFinite(r) ? [
		R(e),
		R(t),
		R(n),
		R(r)
	] : null;
}
function q(e) {
	if (e === "transparent" || e === "rgba(0, 0, 0, 0)") return re;
	let t = e.charCodeAt(0);
	if (t === 35) {
		let t = L.exec(e);
		return t ? G(t[1] ?? "") : void 0;
	}
	let n = e.indexOf("(");
	if (n < 0) return fe.get(e.toLowerCase());
	let r = ae.exec(e);
	if (r) return K(he(r[1] ?? ""), he(r[2] ?? ""), he(r[3] ?? ""), U(r[4]));
	let i = oe.exec(e);
	if (i) return K(U(i[1]), U(i[2]), U(i[3]), U(i[4]));
	if (t === 104 || t === 72) {
		let t = se.exec(e);
		if (t) {
			let e = B(t[1] ?? ""), n = Number.parseFloat(t[2] ?? "") / 100, r = Number.parseFloat(t[3] ?? "") / 100, i = U(t[4]);
			if (!Number.isFinite(e) || !Number.isFinite(n) || !Number.isFinite(r) || !Number.isFinite(i)) return null;
			let a = R(n), o = R(r), s = (e % 360 + 360) % 360, c = (1 - Math.abs(2 * o - 1)) * a, l = s / 60, u = c * (1 - Math.abs(l % 2 - 1)), d = o - c / 2, f = 0, p = 0, m = 0;
			return l < 1 ? (f = c, p = u) : l < 2 ? (f = u, p = c) : l < 3 ? (p = c, m = u) : l < 4 ? (p = u, m = c) : l < 5 ? (f = u, m = c) : (f = c, m = u), [
				R(f + d),
				R(p + d),
				R(m + d),
				R(i)
			];
		}
	} else if (t === 111 || t === 79) {
		let t = ce.exec(e);
		if (t) {
			let e = U(t[1]), n = t[2] ?? "", r = t[3] ?? "";
			return V(e, n.endsWith("%") ? Number.parseFloat(n) / 100 * .4 : Number.parseFloat(n), r.endsWith("%") ? Number.parseFloat(r) / 100 * .4 : Number.parseFloat(r), U(t[4]));
		}
		let n = le.exec(e);
		if (n) {
			let e = U(n[1]), t = n[2] ?? "", r = Math.max(0, t.endsWith("%") ? Number.parseFloat(t) / 100 * .4 : Number.parseFloat(t)), i = B(n[3] ?? "") * Math.PI / 180;
			return V(e, r * Math.cos(i), r * Math.sin(i), U(n[4]));
		}
	} else if ((t === 99 || t === 67) && e.slice(0, n).toLowerCase() === "color-mix") return H(e);
}
var J;
function ge() {
	if (J !== void 0) return J;
	if (typeof OffscreenCanvas < "u") J = new OffscreenCanvas(1, 1).getContext("2d", { willReadFrequently: !0 });
	else if (typeof document < "u") {
		let e = document.createElement("canvas");
		e.width = 1, e.height = 1, J = e.getContext("2d", { willReadFrequently: !0 });
	} else J = null;
	return J;
}
function _e(e) {
	let t = ge();
	if (!t) return null;
	t.fillStyle = "#000", t.fillStyle = e;
	let n = t.fillStyle;
	if (t.fillStyle = "#fff", t.fillStyle = e, t.fillStyle !== n) return null;
	let r = typeof n == "string" ? q(n) : void 0;
	if (r !== void 0) return r;
	t.clearRect(0, 0, 1, 1), t.fillRect(0, 0, 1, 1);
	let [i = 0, a = 0, o = 0, s = 0] = t.getImageData(0, 0, 1, 1).data;
	return s === 0 ? re : [
		i / 255,
		a / 255,
		o / 255,
		s / 255
	];
}
function ve(e) {
	let t = e.trim(), n = I.get(t);
	if (n !== void 0) return n;
	let r = q(t), i = r === void 0 ? _e(t) : r;
	return I.size >= ie && I.clear(), I.set(t, i), i;
}
function Y(e) {
	let t = (e) => Math.round(R(e) * 255);
	return `rgba(${t(e[0])}, ${t(e[1])}, ${t(e[2])}, ${R(e[3])})`;
}
function X(e, t, n) {
	if (!e.includes("var(")) return e;
	let r = n ?? getComputedStyle(t), i = "", a = 0;
	for (; a < e.length;) {
		let n = e.indexOf("var(", a);
		if (n < 0) {
			i += e.slice(a);
			break;
		}
		i += e.slice(a, n);
		let o = 0, s = n + 3;
		for (; s < e.length; s += 1) if (e[s] === "(") o += 1;
		else if (e[s] === ")" && --o === 0) break;
		let c = e.slice(n + 4, s), l = c.indexOf(","), u = (l < 0 ? c : c.slice(0, l)).trim(), d = r.getPropertyValue(u).trim();
		i += d || (l < 0 ? "" : X(c.slice(l + 1).trim(), t, r)), a = s + 1;
	}
	return i;
}
function ye(e, t, n) {
	return ve(X(e, t, n));
}
function be(e) {
	if (!e || e[3] < .45) return null;
	let t = .2126 * e[0] + .7152 * e[1] + .0722 * e[2];
	return t < .52 ? "dark" : t > .78 ? "light" : null;
}
var xe = {
	light: [.34, .48],
	dark: [.46, .63]
}, Se = .35, Ce = .25, we = 1.5, Te = .5, Ee = .29, De = .55, Oe = .06, ke = 1, Ae = 88;
function je(e) {
	return {
		target: null,
		heard: null,
		shown: null,
		tone: e,
		mix: +(e === "dark"),
		labels: +(e === "dark"),
		pending: null,
		pendingFor: 0
	};
}
function Me(e, t, n) {
	return !n && Math.min(e, t) <= Ae;
}
function Ne(e) {
	return {
		luma: e.luma,
		contrast: e.contrast,
		bright: e.bright,
		detail: e.detail
	};
}
function Pe(e, t, n) {
	if (e.tintTone) return e.tintTone;
	if (!t) return e.kind === "clear" ? Fe(e.appearance, null) : e.appearance;
	if (e.kind === "clear") return Fe(n, t);
	if (!e.flips) return e.appearance;
	let [r, i] = xe[e.appearance];
	return t.luma > i ? "light" : t.luma < r ? "dark" : n;
}
function Fe(e, t) {
	if (!t) return e;
	let n = t.luma > .7 && t.contrast < .22, r = t.luma < .6 || t.contrast > .32;
	return e === "light" ? r ? "dark" : "light" : n ? "light" : "dark";
}
function Ie(e, t, n, r) {
	if (!n || Pe(e, r, t) !== Pe(e, n, t)) return !0;
	if (e.kind === "clear") {
		let e = Q(n), t = Q(r);
		return Math.abs(t.dim - e.dim) >= Oe || Math.abs(t.frost - e.frost) >= ke;
	}
	return Math.abs(r.luma - n.luma) > Le || Math.abs(r.contrast - n.contrast) > Le || Math.abs(r.bright - n.bright) > Le || Math.abs(r.detail - n.detail) > Le;
}
var Le = .03, Re = .45;
function ze(e, t, n) {
	let r = t.kind === "clear" ? Re : 1;
	if (!e.heard || r >= 1) return {
		...e,
		heard: n
	};
	let i = e.heard;
	return {
		...e,
		heard: {
			luma: i.luma + (n.luma - i.luma) * r,
			contrast: i.contrast + (n.contrast - i.contrast) * r,
			bright: i.bright + (n.bright - i.bright) * r,
			detail: i.detail + (n.detail - i.detail) * r
		}
	};
}
function Be(e, t, n) {
	return Ie(t, e.tone, e.target, n) ? {
		state: {
			...e,
			target: n
		},
		changed: !0
	} : {
		state: e,
		changed: !1
	};
}
var Z = (e) => Ke(.1, .4, e.detail);
function Q(e) {
	let t = Z(e);
	return {
		dim: Se * Ke(.3, .75, Math.max(e.luma, 2 * e.bright)) + Ce * t * Ke(.03, .2, e.bright),
		frost: 3 * t
	};
}
function Ve(e, t, n, r) {
	let i = Math.max(0, Math.min(n, .1)), a = e.target, o = e.shown, s = !1;
	if (a) {
		if (!o || r) o = a;
		else if (o !== a) {
			let e = 1 - Math.exp(-i / (t.kind === "clear" ? De : Ee)), n = o.luma + (a.luma - o.luma) * e, r = o.contrast + (a.contrast - o.contrast) * e, c = o.bright + (a.bright - o.bright) * e, l = o.detail + (a.detail - o.detail) * e;
			Math.abs(n - a.luma) > .004 || Math.abs(r - a.contrast) > .004 || Math.abs(c - a.bright) > .004 || Math.abs(l - a.detail) > .004 ? (o = {
				luma: n,
				contrast: r,
				bright: c,
				detail: l
			}, s = !0) : o = a;
		}
	}
	let c = Pe(t, a ?? o, e.tone), l = e.tone, u = null, d = 0;
	c !== e.tone && (d = (e.pending === c ? e.pendingFor : 0) + i, !e.shown || t.tintTone || d >= .35 ? (l = c, d = 0) : (u = c, s = !0));
	let f = +((t.kind === "clear" || !t.flips ? t.appearance : l) === "dark"), p = i / C, m = (e, t) => t > e ? Math.min(t, e + p) : Math.max(t, e - p), h = e.mix;
	r || !t.flips || !e.shown ? h = f : h !== f && (h = m(h, f), h !== f && (s = !0));
	let g = +(l === "dark"), _ = e.labels;
	return r || !e.shown ? _ = g : _ !== g && (_ = m(_, g), _ !== g && (s = !0)), o === e.shown && l === e.tone && h === e.mix && _ === e.labels && u === e.pending && d === e.pendingFor ? {
		state: e,
		moving: s
	} : {
		state: {
			...e,
			target: a,
			shown: o,
			tone: l,
			mix: h,
			labels: _,
			pending: u,
			pendingFor: d
		},
		moving: s
	};
}
function He(e, t, n) {
	if (n <= 0) return e;
	if (n >= 1) return t;
	let r = n * n * (3 - 2 * n), i = (e, t) => e + (t - e) * r, a = e.shadow && t.shadow ? {
		x: i(e.shadow.x, t.shadow.x),
		y: i(e.shadow.y, t.shadow.y),
		blur: i(e.shadow.blur, t.shadow.blur),
		spread: i(e.shadow.spread, t.shadow.spread),
		color: [
			0,
			0,
			0,
			i(e.shadow.color[3], t.shadow.color[3])
		]
	} : r < .5 ? e.shadow : t.shadow;
	return {
		...r < .5 ? e : t,
		frost: i(e.frost, t.frost),
		bezel: i(e.bezel, t.bezel),
		pull: i(e.pull, t.pull),
		falloff: i(e.falloff, t.falloff),
		sharp: i(e.sharp, t.sharp),
		rimSharp: i(e.rimSharp, t.rimSharp),
		lift: i(e.lift, t.lift),
		gain: i(e.gain, t.gain),
		curve: i(e.curve, t.curve),
		saturation: i(e.saturation, t.saturation),
		shine: i(e.shine, t.shine),
		sheen: i(e.sheen, t.sheen),
		hairline: i(e.hairline, t.hairline),
		hairlineCap: i(e.hairlineCap, t.hairlineCap),
		dim: i(e.dim, t.dim),
		shadow: a
	};
}
function Ue(e, t, n, r = +(n === "dark")) {
	if (!t) return e;
	let i = Z(t), a = e.shadow;
	if (e.kind === "clear") {
		let n = Q(t), i = Math.max(e.frost, Ge(n.frost)), o = r * r * (3 - 2 * r), s = We(n.dim * o), c = a ? {
			...a,
			color: [
				0,
				0,
				0,
				We(a.color[3])
			]
		} : null;
		return {
			...e,
			frost: i,
			dim: s,
			shadow: c
		};
	}
	let o = Math.round(i * 12) / 64, s = We(e.dim), c = null;
	if (a) {
		let e = t.luma * (1 - i) * (1 - Ke(.1, .4, t.contrast)), n = (1 + we * i) * (1 - Te * Ke(.6, .95, e));
		c = {
			...a,
			color: [
				0,
				0,
				0,
				We(Math.min(1, a.color[3] * n))
			]
		};
	}
	if (o === 0) return {
		...e,
		dim: s,
		shadow: c
	};
	let l = 1 - o;
	return {
		...e,
		lift: e.lift * l + (1 - r) * o,
		gain: e.gain * l,
		curve: e.curve * l,
		saturation: e.saturation * l,
		dim: s,
		shadow: c
	};
}
function We(e) {
	return Math.round(e * 128) / 128;
}
function Ge(e) {
	return Math.round(e / 1.5) * 1.5;
}
function Ke(e, t, n) {
	let r = Math.min(1, Math.max(0, (n - e) / (t - e)));
	return r * r * (3 - 2 * r);
}
// src/core/material.ts
var qe = (e) => Math.min(1, Math.max(0, e)), Je = (e, t, n) => e + (t - e) * n;
function Ye(e) {
	return e === "clear" ? 0 : e === "tinted" ? 1 : e === void 0 || e === "default" || !Number.isFinite(e) ? .5 : qe(e);
}
function Xe(e) {
	return qe((e - 64) / 96);
}
var Ze = {
	light: {
		sharp: 0,
		rimSharp: 0
	},
	dark: {
		sharp: 0,
		rimSharp: 0
	}
}, Qe = {
	light: {
		shine: .165,
		sheen: .099,
		hairline: .34,
		hairlineCap: .3
	},
	dark: {
		shine: .22,
		sheen: .0825,
		hairline: .34,
		hairlineCap: 0
	}
}, $e = {
	light: {
		frost: 10,
		lift: 128 / 255,
		gain: .55,
		curve: .06,
		saturation: 1.2
	},
	dark: {
		frost: 10,
		lift: 30 / 255,
		gain: .83,
		curve: .405,
		saturation: 1.3
	}
};
function et(e) {
	let { kind: t, appearance: n, tint: r } = e, i = n === "dark", a = Math.max(1, Math.min(e.width, e.height)), o = e.floating ? 1 : Xe(a), s = Qe[n], c = qe(e.shadowLift ?? 0), l = e.floating ? st(i) : c > 0 ? ot(at(o), st(i), c) : at(o);
	if (t === "clear") return {
		kind: t,
		appearance: n,
		frost: e.floating ? 3 : 0,
		bezel: Math.min(20, a * .36),
		pull: Math.min(1.3, 120 / a),
		falloff: 0,
		dispersion: .22,
		sharp: 0,
		rimSharp: 0,
		lift: 0,
		gain: 1,
		curve: 0,
		saturation: 1,
		shine: s.shine,
		sheen: s.sheen,
		hairline: s.hairline,
		hairlineCap: s.hairlineCap,
		tint: r,
		dim: 0,
		shadow: l
	};
	let u = Ye(e.tintAmount), d = $e[n], f = Ze[n], p = u - .5, m = 1 - (i ? .3 : .5) * p;
	return {
		kind: t,
		appearance: n,
		frost: d.frost * (1 + .8 * p),
		bezel: Math.min(20, a * .25),
		pull: Math.min(1, 120 / a),
		falloff: 0,
		dispersion: 0,
		sharp: f.sharp,
		rimSharp: f.rimSharp,
		lift: i ? d.lift : qe(d.lift * (1 + .5 * p)),
		gain: d.gain * m,
		curve: d.curve * m,
		saturation: d.saturation * (1 - .4 * p),
		shine: i ? .275 : .198,
		sheen: s.sheen,
		hairline: i ? .46 : .38,
		hairlineCap: s.hairlineCap,
		tint: r,
		dim: 0,
		shadow: l
	};
}
var tt = {
	x: 0,
	y: 7,
	blur: 4.4,
	spread: 0,
	color: [
		0,
		0,
		0,
		.012
	]
}, nt = {
	x: 0,
	y: 8,
	blur: 24,
	spread: 0,
	color: [
		0,
		0,
		0,
		.06
	]
}, rt = {
	x: 0,
	y: 8,
	blur: 48,
	spread: 0,
	color: [
		0,
		0,
		0,
		.12
	]
}, it = {
	x: 0,
	y: 8,
	blur: 48,
	spread: 0,
	color: [
		0,
		0,
		0,
		.18
	]
};
function at(e) {
	if (e <= 0) return tt;
	if (e >= 1) return nt;
	let t = Je(2.2, 12, e);
	return {
		x: 0,
		y: Je(7, 8, e),
		blur: t * 2,
		spread: 0,
		color: [
			0,
			0,
			0,
			Je(.012, .06, e)
		]
	};
}
function ot(e, t, n) {
	return {
		x: Je(e.x, t.x, n),
		y: Je(e.y, t.y, n),
		blur: Je(e.blur, t.blur, n),
		spread: Je(e.spread, t.spread, n),
		color: [
			0,
			0,
			0,
			Je(e.color[3], t.color[3], n)
		]
	};
}
function st(e) {
	return e ? it : rt;
}
function ct(e, t = 0) {
	let n = 2, r = e.shadow;
	if (r && r.color[3] > 0) {
		let e = r.blur / 2;
		n = Math.max(n, 2.5 * e + Math.max(Math.abs(r.x), Math.abs(r.y)) + Math.max(0, r.spread));
	}
	if (t > 0) {
		let e = Math.min(1.5, Math.max(.25, t / 2 / 42));
		n = Math.max(n, 22.5 * e + 6 * e);
	}
	return Math.ceil(n);
}
var lt = (e) => !("animationName" in e || "transitionProperty" in e) && e.id !== "lg-glide" && e.id !== "lg-panel";
function ut(e, t) {
	let n = /* @__PURE__ */ new Map(), r = /* @__PURE__ */ new Map(), i = [], a = /* @__PURE__ */ new WeakMap(), o = new AbortController(), s = {
		capture: !0,
		passive: !0,
		signal: o.signal
	}, c = -Infinity, l = -Infinity, u = !1, d = 0, f = (e) => !e.closest("[data-lg-ignore]") && (e.hasAttribute("data-lg-surface") || e.childElementCount !== 0 && e.querySelector("[data-lg-surface]") !== null), p = (e, r, i) => {
		if (!(e instanceof Element) || !f(e)) return;
		let a = n.get(e);
		a || (a = /* @__PURE__ */ new Set(), n.set(e, a)), a.add(r + i), t();
	}, m = (e, r, i) => {
		if (n.size === 0 || !(e instanceof Element)) return;
		let a = n.get(e);
		a && (a.delete(r + i), a.size === 0 && n.delete(e), t());
	}, h = (e) => {
		r.delete(e) && t();
	}, g = () => {
		if (n.size > 0) for (let e of n.keys()) e.isConnected || n.delete(e);
		if (r.size > 0) for (let [e, t] of r) t.isConnected && e.playState === "running" || r.delete(e);
		return n.size > 0 || r.size > 0;
	}, _ = (t = !0) => {
		if (c = performance.now(), u = !1, i = [], typeof e.getAnimations != "function") return r.clear(), !1;
		let n = !1;
		for (let t of e.getAnimations()) {
			if (t.playState !== "running" || t.id === "lg-panel" || (lt(t) && i.push(t), r.has(t))) continue;
			let e = typeof KeyframeEffect < "u" && t.effect instanceof KeyframeEffect ? t.effect.target : null, s = a.get(t);
			if (s === void 0 && (s = e !== null && f(e), a.set(t, s), s)) {
				let e = () => h(t);
				t.addEventListener("finish", e, { signal: o.signal }), t.addEventListener("cancel", e, { signal: o.signal }), t.addEventListener("remove", e, { signal: o.signal });
			}
			s && e && (r.set(t, e), n = !0);
		}
		if (t && r.size > 0) for (let [e, t] of r) t.isConnected && e.playState === "running" || r.delete(e);
		return n;
	}, v = (e) => {
		let t = e && !u ? 250 : 16;
		return (u || performance.now() - c >= t) && _(!1), g();
	};
	e.addEventListener("transitionrun", (e) => p(e.target, "t:", e.propertyName), s), e.addEventListener("transitionend", (e) => m(e.target, "t:", e.propertyName), s), e.addEventListener("transitioncancel", (e) => m(e.target, "t:", e.propertyName), s), e.addEventListener("animationstart", (e) => p(e.target, "a:", e.animationName), s), e.addEventListener("animationend", (e) => m(e.target, "a:", e.animationName), s), e.addEventListener("animationcancel", (e) => m(e.target, "a:", e.animationName), s);
	let y = () => {
		u = !0, l = performance.now(), d ||= requestAnimationFrame(() => {
			d = 0, (u || c <= l) && _() && t();
		});
	};
	for (let t of [
		"pointerdown",
		"pointerup",
		"click",
		"keydown"
	]) e.addEventListener(t, y, s);
	return {
		get active() {
			return v(!1);
		},
		peek() {
			return g();
		},
		check: v,
		hint() {
			u = !0;
		},
		scriptedAnimations() {
			if (u || performance.now() - c >= 16) _();
			else if (i.length > 0) {
				let e = 0;
				for (let t = 0; t < i.length; t += 1) {
					let n = i[t];
					n.playState === "running" && (e !== t && (i[e] = n), e += 1);
				}
				i.length = e;
			}
			return i;
		},
		destroy() {
			o.abort(), cancelAnimationFrame(d), d = 0, n.clear(), r.clear(), i = [];
		}
	};
}
// src/scene/ios/detect.ts
var dt = () => typeof window < "u" && "GestureEvent" in window && ft();
function ft() {
	return typeof navigator > "u" ? !1 : /\b(iPhone|iPad|iPod)\b/.test(navigator.userAgent) ? !0 : navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1;
}
// src/scene/ios/drag-pad.ts
var pt = {
	extent: 4e5,
	period: 120,
	idleMs: 150,
	haltFrames: 1
};
function mt(e, t) {
	let n = e.scrollLeft, r = e.scrollTop;
	e.style.overflow = "hidden", e.scrollLeft = n, e.scrollTop = r;
	let i = (t) => requestAnimationFrame(() => {
		t > 1 ? i(t - 1) : e.style.overflow = "";
	});
	i(t);
}
function ht(e, t, n) {
	let r = document.createElement("div");
	r.className = A, r.setAttribute("aria-hidden", "true"), r.setAttribute("data-lg-ignore", "");
	let i = document.createElement("div");
	i.className = s, i.dir = "ltr";
	let a = document.createElement("div");
	a.style.width = `${pt.extent}px`, a.style.height = `${pt.extent}px`, i.append(a), r.append(i), e.append(r);
	let o = pt.extent / 2 - pt.extent / 2 % pt.period, c = new AbortController(), l = {
		passive: !0,
		signal: c.signal
	}, u = 1, d = -1, f = -1, p = -1, m = 0, h = 0, g = null, _ = !1, v = 0, b = 0, x = 0, S = 0, C = NaN, w = NaN, T = null, E = !1, D = () => {
		let t = Math.max(1, window.devicePixelRatio || 1), n = e.clientWidth, r = e.clientHeight;
		(n !== d || r !== f || t !== p) && (u = p = t, d = n, f = r, i.style.width = `${n * u}px`, i.style.height = `${r * u}px`, i.style.transform = `scale(${1 / u})`);
	}, O = (e = !1) => {
		if (!e && (v > 0 || g || _)) return;
		let t = i.scrollLeft, n = i.scrollTop, r = t - o, a = r - r % pt.period, s = n - o, c = s - s % pt.period;
		if (a === 0 && c === 0) return;
		i.scrollLeft = t - a, i.scrollTop = n - c;
		let l = i.scrollLeft, u = i.scrollTop;
		m += t - l, h += n - u, C = l, w = u;
	}, k = () => {
		window.clearTimeout(b), b = window.setTimeout(() => {
			_ && (_ = !1, T?.(), T = null, g = null, t.rest?.()), O();
		}, pt.idleMs);
	}, j = () => {
		if (n.telemetry.tick(y.inputSample), !g) return;
		let e = i.scrollLeft + m, r = i.scrollTop + h;
		if (e === x && r === S) return;
		x = e, S = r, n.telemetry.tick(y.inputUnique);
		let a = {
			x: g.x - (e - g.left) / u,
			y: g.y - (r - g.top) / u
		};
		_ ? t.coast?.(a) : t.move(a);
	}, M = (e) => {
		window.clearTimeout(b), _ = !1, g || O(!0);
		let t = i.scrollLeft + m, r = i.scrollTop + h;
		g = {
			x: e.x,
			y: e.y,
			left: t,
			top: r
		}, x = t, S = r, T ??= n.addSampler(j), n.wake();
	}, N = (e) => {
		E && (E = !1, e && j(), t.up(e), e && t.coast ? (_ = !0, k()) : (g = null, T?.(), T = null, mt(i, pt.haltFrames), k()));
	}, ee = (t) => {
		let n = e.getBoundingClientRect(), r = e.offsetWidth / (n.width || 1), i = e.offsetHeight / (n.height || 1);
		return {
			x: (t.clientX - n.left) * r,
			y: (t.clientY - n.top) * i
		};
	};
	i.addEventListener("pointerdown", (e) => {
		if (e.pointerType !== "touch" || E) return;
		let n = ee(e);
		t.down(n) && (E = !0, M(n));
	}, l);
	let te = (e) => {
		v = e.targetTouches.length, v === 0 && (N(e.type === "touchend"), k());
	};
	i.addEventListener("touchstart", (e) => {
		v = e.targetTouches.length, n.wake();
	}, l), i.addEventListener("touchend", te, l), i.addEventListener("touchcancel", te, l), i.addEventListener("scroll", () => {
		!E && !_ && v === 0 && i.scrollLeft === C && i.scrollTop === w ? (C = NaN, w = NaN) : (k(), (E || _ || v > 0) && n.wake());
	}, l), i.addEventListener("contextmenu", (e) => e.preventDefault(), { signal: c.signal });
	let P = typeof ResizeObserver < "u" ? new ResizeObserver(D) : null;
	P?.observe(e);
	let F = typeof matchMedia == "function" ? matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`) : null, ne = () => {
		F?.removeEventListener?.("change", ne), F = typeof matchMedia == "function" ? matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`) : null, F?.addEventListener?.("change", ne), D();
	};
	return F?.addEventListener?.("change", ne), D(), O(!0), {
		element: r,
		get active() {
			return E;
		},
		destroy() {
			c.abort(), P?.disconnect(), F?.removeEventListener?.("change", ne), window.clearTimeout(b), T?.(), r.remove();
		}
	};
}
// src/scene/ios/rate.ts
function gt(e) {
	let t = e.ownerDocument, n = t.createElement("div");
	n.className = v, n.setAttribute("aria-hidden", "true"), n.setAttribute("data-lg-ignore", ""), e.append(n);
	let r = t.createElement("span");
	return r.className = _, {
		hold() {
			r.isConnected || n.append(r);
		},
		release() {
			r.isConnected && r.remove();
		},
		destroy() {
			n.remove();
		}
	};
}
function _t(e) {
	let t = e.rect, n = Math.max(e.magnify, .05), r = n < 1 ? (1 / n - 1) * Math.max(t.width, t.height) * .5 : 0, i = e.role, a = 0;
	if (i === "body") {
		let e = Math.min(t.width, t.height);
		a = Math.max(60, .25 * e);
	} else if (i === "thumb") {
		let t = e.expansion ?? e.lift;
		a = Math.abs(50 - 41 * t) * e.lift;
	} else if (i === "lens") {
		let n = Math.min(t.width, t.height), r = e.expansion ?? e.lift;
		a = e.selectionLens ? (9 * Math.abs(r) + n / 19) * e.lift : .101 * n * e.lift;
	}
	return 4 + r + a;
}
function vt(e) {
	let t = Math.min(1.5, Math.max(.25, Math.min(e.rect.width, e.rect.height) / 84));
	return (e.role === "slider" || e.role === "thumb" ? 46 : 33) * t;
}
function yt(e, t) {
	let n = 0, r = 0, i = t.width, a = t.height;
	for (let t = 0; t < e.length; t += 1) {
		let o = e[t], s = o.role;
		if (s === "pill") continue;
		let c = o.rect, l = 3 + (s !== "body" && o.lift > 0 ? vt(o) : 0);
		n = Math.max(n, l - c.x, c.x + c.width + l - i), r = Math.max(r, l - c.y, c.y + c.height + l - a);
	}
	return {
		x: n,
		y: r
	};
}
// src/scene/ios/room.ts
var bt = {
	restPx: 30,
	lensPx: {
		x: 18,
		y: 12
	},
	worthPx: 16,
	holdMs: 1e3
}, xt = {
	x: bt.restPx,
	y: bt.restPx
};
function St(e) {
	if (e <= 0) return xt;
	let t = vt({
		role: "lens",
		rect: {
			width: e,
			height: e
		}
	});
	return {
		x: Math.ceil(t) + bt.lensPx.x,
		y: Math.ceil(t) + bt.lensPx.y
	};
}
function Ct() {
	let e = null, t = {
		x: 0,
		y: 0
	}, n = -Infinity;
	return {
		get until() {
			return n;
		},
		wants(r, i, a, o, s) {
			return r !== e && (t = yt(r, i)), e = r, (t.x + a > o.x || t.y + a > o.y) && (n = s + bt.holdMs), s < n;
		}
	};
}
// src/scene/stacking.ts
var wt = (e, t) => {
	if (e.position !== "static") return !0;
	if (t === null) return !1;
	let n = t.display;
	return n === "flex" || n === "inline-flex" || n === "grid" || n === "inline-grid";
};
function Tt(e, t, n) {
	return !!(e === e.ownerDocument.documentElement || t.position === "fixed" || t.position === "sticky" || t.zIndex !== "auto" && wt(t, n) || t.opacity !== "1" && parseFloat(t.opacity) < 1 || t.transform !== "none" || t.translate !== "none" || t.rotate !== "none" || t.scale !== "none" || t.filter !== "none" || (t.backdropFilter ?? "none") !== "none" || t.clipPath !== "none" || (t.maskImage ?? "none") !== "none" || t.mixBlendMode !== "normal" || t.isolation === "isolate" || t.willChange !== "auto" && /\b(transform|opacity|filter|translate|rotate|scale)\b/.test(t.willChange) || t.contain !== "none" && /\b(layout|paint|strict|content)\b/.test(t.contain) || t.containerType === "size" || t.containerType === "inline-size");
}
function Et(e) {
	if (e.length === 0) return /* @__PURE__ */ new Map();
	if (e.length === 1) return /* @__PURE__ */ new Map([[e[0], 1]]);
	let t = /* @__PURE__ */ new Map(), n = /* @__PURE__ */ new Map(), r = (e) => {
		let t = n.get(e);
		return t || (t = getComputedStyle(e), n.set(e, t)), t;
	}, i = (e) => {
		let n = t.get(e);
		if (!n) {
			let i = r(e), a = e.parentElement ? r(e.parentElement) : null, o = i.zIndex !== "auto" && wt(i, a) && parseInt(i.zIndex, 10) || 0;
			n = {
				context: Tt(e, i, a),
				z: o
			}, t.set(e, n);
		}
		return n;
	}, a = /* @__PURE__ */ new Map();
	for (let t of e) {
		let e = [t];
		for (let n = t.parentElement; n; n = n.parentElement) i(n).context && e.push(n);
		a.set(t, e);
	}
	let o = (e, t) => {
		if (e === t) return 0;
		if (e.contains(t)) return -1;
		if (t.contains(e)) return 1;
		let n = a.get(e) ?? [e], r = a.get(t) ?? [t], o = n.length - 1, s = r.length - 1;
		for (; o > 0 && s > 0 && n[o] === r[s];) --o, --s;
		let c = n[o] ?? e, l = r[s] ?? t, u = i(c).z, d = i(l).z;
		return u === d ? c.compareDocumentPosition(l) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1 : u - d;
	}, s = [...e].sort(o);
	return new Map(s.map((e, t) => [e, t + 1]));
}
var Dt = [
	"transform",
	"translate",
	"rotate",
	"scale"
], Ot = (e) => Dt.includes(e);
function kt(e, t) {
	let n = 0, r = 0;
	for (let i = t; i < e.length; i += 1) {
		let t = e.charCodeAt(i);
		if (t === 92) i += 1;
		else if (r) t === r && (r = 0);
		else if (t === 34 || t === 39) r = t;
		else if (t === 40) n += 1;
		else if (t === 41) n = Math.max(0, n - 1);
		else if (t === 59 && n === 0) return i;
	}
	return e.length;
}
function At(e) {
	let t = {
		rest: [],
		transforms: {}
	};
	for (let n = 0;;) {
		let r = kt(e, n), i = e.slice(n, r), a = i.indexOf(":"), o = (a < 0 ? "" : i.slice(0, a)).trim().toLowerCase();
		if (Ot(o) ? t.transforms[o] = i.slice(a + 1).trim() : i.trim() && t.rest.push(i.trim()), r >= e.length) return t;
		n = r + 1;
	}
}
var jt = (e) => e >= 9 && e <= 13 || e === 32 || e === 160 || e === 5760 || e >= 8192 && e <= 8202 || e === 8232 || e === 8233 || e === 8239 || e === 8287 || e === 12288 || e === 65279;
function Mt(e, t, n, r) {
	if (n - t !== r.length) return !1;
	for (let n = 0; n < r.length; n += 1) {
		let i = e.charCodeAt(t + n);
		if ((i >= 65 && i <= 90 ? i + 32 : i) !== r.charCodeAt(n)) return !1;
	}
	return !0;
}
function Nt(e, t, n) {
	let r = e.indexOf("/*", t);
	if (r >= 0 && r + 2 <= n) return !0;
	for (let r = e.indexOf("(", t + 3); r >= 0 && r < n;) {
		if (Mt(e, r - 3, r, "var")) return !0;
		r = e.indexOf("(", r + 1);
	}
	return !1;
}
var Pt = [
	"none",
	"initial",
	"inherit",
	"unset",
	"revert",
	"revert-layer"
];
function Ft(e, t, n) {
	for (; t < n && jt(e.charCodeAt(t));) t += 1;
	for (; n > t && jt(e.charCodeAt(n - 1));) --n;
	if (n - t >= 9 && Mt(e, n - 9, n, "important")) {
		let r = n - 9;
		for (; r > t && jt(e.charCodeAt(r - 1));) --r;
		if (r > t && e.charCodeAt(r - 1) === 33) for (n = r - 1; n > t && jt(e.charCodeAt(n - 1));) --n;
	}
	if (t === n) return !1;
	for (let r of Pt) if (Mt(e, t, n, r)) return !1;
	return !Nt(e, t, n);
}
function It(e, t, n) {
	let r = e.indexOf(":", t);
	if (r < 0 || r >= n) return -1;
	for (; t < r && jt(e.charCodeAt(t));) t += 1;
	for (; r > t && jt(e.charCodeAt(r - 1));) --r;
	for (let n = 0; n < Dt.length; n += 1) if (Mt(e, t, r, Dt[n])) return n;
	return -1;
}
function Lt(e, t, n, r, i, a) {
	for (; t < n && jt(e.charCodeAt(t));) t += 1;
	for (; n > t && jt(e.charCodeAt(n - 1));) --n;
	for (; i < a && jt(r.charCodeAt(i));) i += 1;
	for (; a > i && jt(r.charCodeAt(a - 1));) --a;
	if (n - t !== a - i) return !1;
	for (let a = 0; t + a < n; a += 1) if (e.charCodeAt(t + a) !== r.charCodeAt(i + a)) return !1;
	return !0;
}
function Rt(e, t) {
	let n = Math.min(e.length, t.length), r = 0;
	for (; r < n && e.charCodeAt(r) === t.charCodeAt(r);) r += 1;
	let i = 0;
	for (; i < n - r && e.charCodeAt(e.length - 1 - i) === t.charCodeAt(t.length - 1 - i);) i += 1;
	let a = -1, o = -1, s = 0, c = 0, l = -1;
	for (let t = 0;;) {
		let n = kt(e, t), i = It(e, t, n);
		if (i >= 0 && (s & 1 << i && (c |= 1 << i), s |= 1 << i), a < 0 && n >= r && (a = t, o = n, l = i), n >= e.length) break;
		t = n + 1;
	}
	let u = e.length - i;
	if (o < u) return;
	let d = kt(t, a);
	if (d - (t.length - i) !== o - u) return;
	let f = It(t, a, d);
	if (l < 0 && f < 0) return Lt(e, a, o, t, a, d);
	if (l !== f || c & 1 << l) return;
	let p = e.indexOf(":", a) + 1, m = t.indexOf(":", a) + 1;
	return Lt(e, p, o, t, m, d) || Ft(e, p, o) && Ft(t, m, d);
}
function zt(e, t) {
	if (e === t) return !0;
	if (e !== null && t !== null) {
		let n = Rt(e, t);
		if (n !== void 0) return n;
	}
	let n = At(e ?? ""), r = At(t ?? "");
	if (n.rest.length !== r.rest.length) return !1;
	for (let e = 0; e < n.rest.length; e += 1) if (n.rest[e] !== r.rest[e]) return !1;
	for (let e of Dt) {
		let t = n.transforms[e], i = r.transforms[e];
		if (t !== i && !(t !== void 0 && i !== void 0 && Ft(t, 0, t.length) && Ft(i, 0, i.length))) return !1;
	}
	return !0;
}
// src/scene/surface.ts
function Bt(e, t, n) {
	let r = e.trim();
	if (!r || r === "0px" || r === "0") return 0;
	if (r.indexOf(" ") < 0 && r.indexOf("	") < 0) {
		let e = parseFloat(r);
		return Number.isFinite(e) ? r.endsWith("%") ? e / 100 * Math.min(t, n) : e : 0;
	}
	let i = r.split(/\s+/), a = i[0], o = a ? parseFloat(a) : 0, s = Number.isFinite(o) ? a?.endsWith("%") ? o / 100 * t : o : 0, c = i[1], l = c ? parseFloat(c) : 0, u = Number.isFinite(l) ? c?.endsWith("%") ? l / 100 * n : l : 0;
	return Math.min(s, u);
}
function Vt(e, t, n) {
	return k([
		Bt(e.borderTopLeftRadius, t, n),
		Bt(e.borderTopRightRadius, t, n),
		Bt(e.borderBottomRightRadius, t, n),
		Bt(e.borderBottomLeftRadius, t, n)
	], {
		width: t,
		height: n
	});
}
function Ht(e, t) {
	return !(t.visibility !== "visible" || t.contentVisibility === "hidden" || typeof e.checkVisibility == "function" && !e.checkVisibility({
		visibilityProperty: !0,
		contentVisibilityAuto: !0
	}));
}
var Ut = /* @__PURE__ */ new WeakMap();
function Wt(e) {
	let t = Ut.get(e);
	return t || (t = getComputedStyle(e), Ut.set(e, t)), t;
}
var Gt = (e) => {
	let t = e.opacity;
	if (t === "1" || t === "") return 1;
	if (t === "0") return 0;
	let n = parseFloat(t);
	return Number.isFinite(n) ? n : 1;
}, Kt = [];
function qt(e, t, n) {
	let r = t.get(e);
	if (r !== void 0) return r;
	let i = e.parentElement, a = i ? t.get(i) : 1;
	if (a !== void 0) {
		let r = a * Gt(n ?? Wt(e));
		return t.set(e, r), r;
	}
	let o = Kt;
	o.length = 0;
	let s = 1;
	for (let n = e; n; n = n.parentElement) {
		let e = t.get(n);
		if (e !== void 0) {
			s = e;
			break;
		}
		o.push(n);
	}
	for (let e = o.length - 1; e >= 0; --e) {
		let r = o[e];
		s *= Gt(e === 0 && n ? n : Wt(r)), t.set(r, s);
	}
	return o.length = 0, s;
}
function Jt(e) {
	let t = e.createElement("canvas");
	return t.width = t.height = 1, t.setAttribute("data-lg-canvas", ""), t.setAttribute("aria-hidden", "true"), t.setAttribute("data-lg-ignore", ""), t.tabIndex = -1, t;
}
function Yt(e, t, n, r, i, a) {
	let o = (t.width > 0 ? e.width / t.width : 1) || 1, s = (t.height > 0 ? e.height / t.height : 1) || 1, [c, l, u, d] = n, f = -d, p = -c, m = t.width + l, h = t.height + u, g = i >= .5 ? i + .5 : 0, _ = g > 0 ? 2.5 * g + Math.max(4, g) + 2 : 0;
	for (let e of r) {
		let t = e.rect, n = _t(e) + _;
		f = Math.min(f, t.x - n), p = Math.min(p, t.y - n), m = Math.max(m, t.x + t.width + n), h = Math.max(h, t.y + t.height + n);
	}
	return e.x + f * o - 1 < a.width && e.x + m * o + 1 > 0 && e.y + p * s - 1 < a.height && e.y + h * s + 1 > 0;
}
function Xt(e) {
	return e.overflowX !== "visible" || e.overflowY !== "visible";
}
function Zt(e, t, n) {
	n === "child" ? (e.parentNode !== t || t.firstChild !== e) && t.prepend(e) : e.nextSibling !== t && t.before(e);
}
var Qt = [
	"position",
	"zIndex",
	"transform",
	"transformOrigin",
	"opacity",
	"visibility"
];
function $t(e) {
	for (let t of Qt) e.style[t] = "";
}
function en(e, t, n, r) {
	let i = e.width, a = e.height;
	for (let e = t.length - 1; e >= 0; --e) {
		let n = t[e].pixels;
		if (Math.abs(i - n.width) <= 1 && Math.abs(a - n.height) <= 1) return e;
	}
	let { width: o, height: s } = e.style;
	if (Math.abs(i - parseFloat(o) * r) <= 1 && Math.abs(a - parseFloat(s) * r) <= 1) return -1;
	for (let e = t.length - 1; e >= 0; --e) if (t[e].frame <= n) return e;
	return -1;
}
function tn(e, t, n) {
	let r = e.translate, i = e.rotate, a = e.scale, o = e.transform, s = !!(r && r !== "none"), c = !!(i && i !== "none"), l = !!(a && a !== "none"), u;
	if (!s && !c && !l) u = o && o !== "none" ? o : "";
	else {
		let e = [];
		if (s) {
			let [n = "0px", i = "0px", a = "0px"] = r.split(/\s+/), o = n.endsWith("%") ? `${parseFloat(n) / 100 * t.width}px` : n, s = i.endsWith("%") ? `${parseFloat(i) / 100 * t.height}px` : i;
			e.push(`translate3d(${o}, ${s}, ${a})`);
		}
		if (c) {
			let t = i.split(/\s+/), n = t[0];
			t.length === 1 ? e.push(`rotate(${n})`) : n === "x" ? e.push(`rotate3d(1, 0, 0, ${t[1]})`) : n === "y" ? e.push(`rotate3d(0, 1, 0, ${t[1]})`) : n === "z" ? e.push(`rotate3d(0, 0, 1, ${t[1]})`) : e.push(`rotate3d(${t.join(", ")})`);
		}
		if (l) {
			let t = a.split(/\s+/);
			e.push(`scale3d(${t[0] ?? "1"}, ${t[1] ?? "1"}, ${t[2] ?? "1"})`);
		}
		o && o !== "none" && e.push(o), u = e.join(" ");
	}
	let d = e.transformOrigin, f = d.indexOf(" "), p, m, h;
	if (f < 0) p = d || "0px", m = "0px", h = "0px";
	else {
		p = d.slice(0, f);
		let e = d.indexOf(" ", f + 1);
		e < 0 ? (m = d.slice(f + 1) || "0px", h = "0px") : (m = d.slice(f + 1, e) || "0px", h = d.slice(e + 1) || "0px");
	}
	let [g, , , _] = n;
	return {
		position: e.position === "fixed" ? "fixed" : "absolute",
		zIndex: e.zIndex,
		transform: u,
		transformOrigin: `${parseFloat(p) + _}px ${parseFloat(m) + g}px ${h}`,
		opacity: e.opacity,
		visibility: e.visibility
	};
}
// src/scene/light.ts
var nn = /* @__PURE__ */ new WeakMap();
function rn(e, t) {
	let n = nn.get(e);
	if (!n) {
		let t = {}, r = /* @__PURE__ */ new Set(), i = () => {
			for (let e of r) e();
		}, a = {
			x: 0,
			y: 0
		}, o = {
			x: 0,
			y: 0
		}, s = NaN, c = NaN, l = (e) => {
			if (e.pointerType === "touch" && e.type === "pointermove" && !e.buttons) return;
			let n = e.clientX, r = e.clientY;
			t.pointer && a.x === n && a.y === r || (a.x = n, a.y = r, t.pointer = a, i());
		}, u = () => {
			t.pointer !== void 0 && (t.pointer = void 0, i());
		}, d = (e) => {
			e.pointerType === "touch" && u();
		}, f = (e) => {
			e.relatedTarget || u();
		}, p, m = (e) => {
			if (e.beta === null || e.gamma === null) return;
			p ??= {
				beta: e.beta,
				gamma: e.gamma
			}, p.beta += (e.beta - p.beta) * .02, p.gamma += (e.gamma - p.gamma) * .02;
			let n = e.gamma - p.gamma, r = e.beta - p.beta;
			o.x = n, o.y = r, t.tilt = o, t.pointer || Math.abs(n - s) <= .01 && Math.abs(r - c) <= .01 || (s = n, c = r, i());
		}, h = {
			capture: !0,
			passive: !0
		};
		e.addEventListener("pointermove", l, h), e.addEventListener("pointerdown", l, h), e.addEventListener("pointerup", d, h), e.addEventListener("pointercancel", d, h), e.document.addEventListener("mouseout", f, h), e.addEventListener("blur", u);
		let g = typeof e.DeviceOrientationEvent?.requestPermission != "function" && "DeviceOrientationEvent" in e;
		g && e.addEventListener("deviceorientation", m, { passive: !0 }), n = {
			light: t,
			wakes: r,
			dispose() {
				e.removeEventListener("pointermove", l, h), e.removeEventListener("pointerdown", l, h), e.removeEventListener("pointerup", d, h), e.removeEventListener("pointercancel", d, h), e.document.removeEventListener("mouseout", f, h), e.removeEventListener("blur", u), g && e.removeEventListener("deviceorientation", m);
			}
		}, nn.set(e, n);
	}
	let r = n;
	return r.wakes.add(t), {
		light: r.light,
		release() {
			r.wakes.delete(t), r.wakes.size === 0 && (r.dispose(), nn.delete(e));
		}
	};
}
var an = -3 * Math.PI / 4;
function on(e, t, n) {
	if (e.pointer) {
		let r = e.pointer.x - t, i = e.pointer.y - n;
		if (r * r + i * i > 1) return Math.atan2(i, r);
	}
	if (e.tilt) {
		let t = -Math.SQRT1_2 + e.tilt.x / 40, n = -Math.SQRT1_2 + e.tilt.y / 40;
		if (t * t + n * n > .0025) return Math.atan2(n, t);
	}
	return an;
}
function sn(e, t, n, r = .09) {
	let i = (t - e) % Math.PI;
	return i > Math.PI / 2 && (i -= Math.PI), i < -Math.PI / 2 && (i += Math.PI), Math.abs(i) < .002 ? {
		angle: e + i,
		moving: !1
	} : {
		angle: e + i * (1 - Math.exp(-Math.max(0, n) / r)),
		moving: !0
	};
}
// src/scene/scene.ts
var cn = (e) => e === void 0 || !Number.isFinite(e) ? 1 : Math.min(1, Math.max(0, e)), ln = (e, t) => e === t || e !== null && t !== null && e[0] === t[0] && e[1] === t[1] && e[2] === t[2] && e[3] === t[3], un = (e, t) => {
	if (e === t) return !0;
	if (e.kind !== t.kind || e.appearance !== t.appearance || e.frost !== t.frost || e.bezel !== t.bezel || e.pull !== t.pull || e.falloff !== t.falloff || e.dispersion !== t.dispersion || e.sharp !== t.sharp || e.rimSharp !== t.rimSharp || e.lift !== t.lift || e.gain !== t.gain || e.curve !== t.curve || e.saturation !== t.saturation || e.shine !== t.shine || e.sheen !== t.sheen || e.hairline !== t.hairline || e.hairlineCap !== t.hairlineCap || e.dim !== t.dim || e.lightAngle !== t.lightAngle || !ln(e.tint, t.tint)) return !1;
	let n = e.shadow, r = t.shadow;
	return n === r || n !== null && r !== null && n.x === r.x && n.y === r.y && n.blur === r.blur && n.spread === r.spread && n.color[0] === r.color[0] && n.color[1] === r.color[1] && n.color[2] === r.color[2] && n.color[3] === r.color[3];
}, dn = (e, t) => e === t || e !== null && t !== null && e.position === t.position && e.zIndex === t.zIndex && e.transform === t.transform && e.transformOrigin === t.transformOrigin && e.opacity === t.opacity && e.visibility === t.visibility, fn = (e, t, n) => e && {
	...e,
	left: e.left + t,
	top: e.top + n
}, pn = (e, t, n) => ({
	...fn(e, t, n),
	cast: fn(e.cast, t, n)
}), mn = (e, t) => {
	e.style.left = `${t.left}px`, e.style.top = `${t.top}px`, e.style.width = `${t.width}px`, e.style.height = `${t.height}px`;
}, hn = (e, t) => {
	mn(e.canvas, t), e.cast && t.cast && mn(e.cast.canvas, t.cast);
}, gn = (e, t) => [
	e[0] + t[0],
	e[1] + t[1],
	e[2] + t[2],
	e[3] + t[3]
], _n = (e, t, n, r, i) => e !== null && e[0] >= t - 1 && e[1] >= n - 1 && e[2] >= r - 1 && e[3] >= i - 1 ? e : null, vn = (e, t) => {
	e.room = gn(e.room ?? e.placedBleed, t);
	let { cast: n } = e;
	n && (n.room = gn(n.room ?? n.bleed, t));
}, yn = (e, t) => {
	let n = t ? "" : "none";
	e.canvas.style.display = n, e.cast && (e.cast.canvas.style.display = n);
}, bn = (e) => {
	e.canvas.remove(), e.cast?.canvas.remove(), e.cast = null;
}, xn = 16, Sn = {
	x: 0,
	y: 0,
	width: 0,
	height: 0
}, Cn = {}, wn = 300, Tn = 7, En = 24, Dn = 120, On = [
	0,
	0,
	0,
	1
], kn = [
	1,
	1,
	1,
	1
], An = {
	luma: 0,
	contrast: 1,
	bright: 0,
	detail: 1
}, jn = { shadow: null }, Mn = [!0, !1], Nn = (e, t) => e === t || Array.isArray(e) && Array.isArray(t) && e[0] === t[0] && e[1] === t[1] && e[2] === t[2] && e[3] === t[3], Pn = (e) => !e || e[3] === 0, Fn = /var\(|currentcolor|light-dark\(|color-mix\(/i, In = (e) => e.hasAttribute("data-lg-menu-popup") || e.hasAttribute("data-lg-popover") || e.hasAttribute("data-lg-dialog-popup"), Ln = 3, Rn = (e, t) => t && !In(e), zn = { matches: !1 }, Bn = (e) => typeof matchMedia == "function" ? matchMedia(e) ?? zn : zn, Vn = (e, t, n) => e ? be(ye(e, t, n ?? void 0)) : null, Hn = null;
function Un(e, t) {
	Hn = {
		createRenderClient: e,
		createCapture: t
	};
}
function Wn(t = {}) {
	let i = t.root ?? document.body, o = i.ownerDocument;
	a(o);
	let s = dt(), l = d({ enabled: t.telemetry ?? !1 });
	l.mark("liquid-glass:scene");
	let u = Bn("(prefers-color-scheme: dark)"), p = Bn("(prefers-reduced-motion: reduce)"), _ = Bn("(pointer: coarse)"), v = t.appearance ?? "auto", b = t.material ?? "regular", x = t.tintAmount, S = t.backdrop, C = t.adaptive ?? !0, w = t.specular ?? !1, E = (e) => e.options.specular ?? w, D = () => v === "auto" ? u.matches ? "dark" : "light" : v, O = (e) => e.options.appearance ?? D(), k = (e) => e.options.adaptive ?? C, A = (e) => (e.options.material ?? b) === "regular" && e.options.appearance === null && e.options.tint === null && e.options.body && Me(e.size.width, e.size.height, e.options.floating), M = 0, N = (e) => {
		let t = e.options.tint, n = e.tintCache;
		if (!t) return n.raw !== null && (n.raw = null, n.dynamic = !1, n.rgba = null, n.tone = null), n;
		if (n.raw === t && (!n.dynamic || n.frame === M)) return n;
		let r = Fn.test(t), i = ye(t, e.element, e.computedStyle ?? void 0);
		return n.raw = t, n.dynamic = r, n.rgba = i, n.tone = be(i), n.frame = M, n;
	}, te = {
		kind: "regular",
		appearance: "light",
		flips: !1,
		tintTone: null
	}, P = (e) => (te.kind = e.options.material ?? b, te.appearance = O(e), te.flips = A(e), te.tintTone = N(e).tone, te), F = null, ne = (e = !1) => {
		if (V || B || !Q || !We) return;
		let t = ae();
		(F === null || t[0] !== F[0] || t[1] !== F[1] || t[2] !== F[2] || t[3] !== F[3] || e) && (F = t, Q.destroy(), Q = We(i, Ye, { backdrop: t }));
	}, re = [], I = null, ie = null, ae = () => {
		let e = null;
		if (S && ie?.option === S ? e = ie.color : S && (I ??= getComputedStyle(i), e = ye(S, i, I), Fn.test(S) || (ie = {
			option: S,
			color: e
		})), e) return e;
		let t = 0;
		for (let e = i; e; e = e.parentElement, t += 1) {
			let n = re[t];
			if (n?.node !== e) {
				re.length = t;
				let r = e === i ? I ??= getComputedStyle(e) : getComputedStyle(e);
				n = {
					node: e,
					style: r,
					text: "",
					color: null
				}, re.push(n);
			}
			let r = n.style.backgroundColor;
			r !== n.text && (n.text = r, n.color = ve(r));
			let a = n.color;
			if (a && !Pn(a)) return a;
		}
		return D() === "dark" ? On : kn;
	}, L = /* @__PURE__ */ new Map(), oe = /* @__PURE__ */ new Map(), se = [], ce = [], le = (e, t) => e.screen.x - t.screen.x, ue = (e, t) => t.screen.width * t.screen.height - e.screen.width * e.screen.height || e.id - t.id, de = (e) => {
		let t = se;
		t.length = 0;
		for (let n of L.values()) {
			let { body: r, floating: i } = n.options;
			n.visible && r && !i && k(n) && !e(n) && (n.screen.width <= 0 || n.screen.height <= 0 || t.push(n));
		}
		if (oe.clear(), t.length < 2) {
			t.length = 0;
			return;
		}
		t.sort(le);
		let n = oe, r = ce;
		for (let e = 0; e < t.length; e += 1) {
			let i = t[e], a = i.screen, o = i.options.material ?? b, s = O(i), c = a.x + a.width, l = a.y + a.height;
			for (let u = e + 1; u < t.length; u += 1) {
				let e = t[u], d = e.screen;
				if (d.x - c > En) break;
				if ((e.options.material ?? b) !== o || O(e) !== s || Math.max(a.x - (d.x + d.width), d.x - c) > En || Math.max(a.y - (d.y + d.height), d.y - l) > En) continue;
				let f = n.get(i), p = n.get(e);
				if (f && p) {
					if (f === p) continue;
					for (let e = 0; e < p.length; e += 1) {
						let t = p[e];
						f.push(t), n.set(t, f);
					}
					p.length = 0;
				} else if (f) f.push(e), n.set(e, f);
				else if (p) p.push(i), n.set(i, p);
				else {
					let t = [i, e];
					r.push(t), n.set(i, t), n.set(e, t);
				}
			}
		}
		for (let e = 0; e < r.length; e += 1) r[e].sort(ue);
		r.length = 0, t.length = 0;
	}, fe = /* @__PURE__ */ new Map(), R = /* @__PURE__ */ new Set(), pe = 1, z = 0, B = !1, V = null, me = 0, H = /* @__PURE__ */ new Set(), he = /* @__PURE__ */ new Set(), U = /* @__PURE__ */ new Set(), W = {
		draw: !1,
		awake: !1
	}, G = !0, K = !0, q = !0, J = !0, ge = !0, _e = "", Y = !1, X = !1, xe = !1, Se = 0, Ce = window.innerWidth, we = window.innerHeight, Te = {
		width: Ce,
		height: we,
		dpr: window.devicePixelRatio || 1
	}, Ee = !1, De = -Infinity, Oe = -Infinity, ke = /* @__PURE__ */ new Float32Array(), Ae = !1, Pe = [], Fe = 0, Ie = 0, Le = -Infinity, Re = () => {
		Fe = 0, !B && !V && l.mark("liquid-glass:drawn");
		let e = Pe.splice(0);
		e.length && requestAnimationFrame(() => e.forEach((e) => e()));
	}, Z = null, Q = null, We = null, Ge = /* @__PURE__ */ new Set(), Ke = null, qe = null, Je = /* @__PURE__ */ new Map(), Ye = {
		surfaceOf(e) {
			let t = e instanceof HTMLElement ? L.get(e) : void 0;
			return t ? {
				id: t.id,
				labelsInGlass: t.options.labelsInGlass,
				body: t.options.body,
				rank: t.rank || void 0
			} : null;
		},
		surfaces: () => L.keys(),
		surfaceRect(e) {
			if (!xe) return null;
			let t = e instanceof HTMLElement ? L.get(e) : void 0;
			return t ? t.visible ? t.measured ? t.screen : null : Sn : null;
		},
		scriptedAnimations: () => i.getRootNode() === o ? it.scriptedAnimations() : null,
		onScrolled() {
			De = performance.now(), K = !0, $.requestFrame();
		},
		send(e, t) {
			if (Z) Z.display(e, t);
			else for (let t of e.bitmaps) t.image.close();
		},
		requestFrame() {
			$.requestFrame();
		},
		busy: () => Y || X || it.active,
		telemetry: l
	}, Xe = (e, t) => {
		if (!(B || V)) {
			l.mark("liquid-glass:engine"), We = t, Z = e({
				pictures: ft(),
				telemetry: l,
				onError: (e) => queueMicrotask(() => sr(e)),
				onLost: () => {
					st(), Fe = 0, H.clear();
					for (let e of L.values()) e.enterFrom = 0, e.enterPolls = 0, e.labelsFrom = 0, e.labelsShown = !1, e.pendingGeometry = e.turn = null, yn(e, !1), e.placed = null, e.element.removeAttribute("data-lg-entered"), e.element.removeAttribute("data-lg-labels"), e.element.toggleAttribute("data-lg-fallback", Rn(e.element, e.options.body));
				},
				onReady: () => {
					B || V || (G = !0, at.drawNow());
				}
			}), Ke = Z.onPresented(xt), qe = Z.onBackdrop((e) => {
				l.mark("liquid-glass:first-reading"), M += 1;
				let t = !1;
				he.clear();
				for (let t = 0; t < e.length; t += 1) {
					let n = e[t], r = Je.get(n.id);
					r && (r.adapt = ze(r.adapt, P(r), Ne(n)), he.add(r));
				}
				U.clear();
				for (let e of he) {
					let n = oe.get(e);
					if (!n || n.length <= 1) {
						let n = e.adapt.heard;
						if (!n || U.has(e)) continue;
						U.add(e);
						let r = Be(e.adapt, P(e), n);
						e.adapt = r.state, r.changed && (t = !0);
						continue;
					}
					let r = 0, i = 0, a = 0, o = 0, s = 0;
					for (let e = 0; e < n.length; e += 1) {
						let t = n[e], c = t.adapt.heard;
						if (!c) continue;
						let l = t.screen.width * t.screen.height;
						l > 0 && (r += l, i += c.luma * l, a += c.contrast * l, o += c.bright * l, s += c.detail * l);
					}
					if (r <= 0) continue;
					let c = 1 / r, l = {
						luma: i * c,
						contrast: a * c,
						bright: o * c,
						detail: s * c
					};
					for (let e = 0; e < n.length; e += 1) {
						let r = n[e];
						if (U.has(r)) continue;
						U.add(r);
						let i = Be(r.adapt, P(r), l);
						r.adapt = i.state, i.changed && (t = !0);
					}
				}
				he.clear(), U.clear(), t && $.requestFrame();
			});
			for (let e of L.values()) Z.attach(e.id, e.canvas);
			F = ae(), Q = We(i, Ye, { backdrop: F });
			for (let e of Ge) e.stop = Q.addSource(e.element);
			G = !0, K = !0, q = !0, ge = !0, _e = "", Z.inFlight() < 2 && at.drawNow();
		}
	}, Ze = !1, Qe = () => {
		Ze || B || V || (Ze = !0, queueMicrotask(() => {
			Ze = !1, !B && !V && G && Z && Q && Z.inFlight() < 2 && at.drawNow();
		}));
	}, $e = s && o.defaultView ? f(o.defaultView, (e) => {
		B || V || e.closest("[data-lg-ignore]") || (K = !0, $.invalidate(e));
	}) : h, tt = NaN, nt = s ? o.createElement("div") : null;
	nt && (nt.className = g, nt.setAttribute("aria-hidden", "true"), nt.setAttribute("data-lg-ignore", ""), o.body.append(nt));
	let rt = s ? gt(o.body) : null, it = ut(o, () => {
		K = !0, $.requestFrame();
	}), at = m({
		gesture: s,
		telemetry: l,
		sample() {
			for (let e of R) e();
		},
		wants(e) {
			if (V) return W.draw = G || Y, W.awake = Ee, W;
			if ((G || Y) && (K || X)) return Ae = !0, W.draw = !0, W.awake = !0, W;
			let t = it.peek();
			(G || Y || t) && (K || X || t) ? Ae = !0 : s || Ee || e - Oe >= 80 ? (Oe = e, Ae = !1, Q?.scrolledFrom(ke) && (G = !0, K = !0, De = e)) : Ae = !0;
			let n = G || Y || t || it.check(!0);
			return W.draw = n, W.awake = n || Ee || e - De < Dn, W;
		},
		inFlight: () => Z?.inFlight() ?? 0,
		draw(e, t) {
			let n = ar(e, t);
			return n && rt?.hold(), n;
		},
		step(e, t) {
			Zn(e, t), G = !0;
		},
		park() {
			rt?.release(), Y = !1, X = !1;
		}
	}), ot = 0, st = () => {
		ot &&= (cancelAnimationFrame(ot), 0);
	}, lt = (e, t) => {
		let n = e.pendingGeometry;
		if (!n) return !1;
		let { boxes: r } = n, i = n.polls > t ? r.length - 1 : en(e.canvas, r, Ie, window.devicePixelRatio || 1);
		return i >= 0 && (hn(e, r[i].box), r.splice(0, i + 1), n.polls = 0), r.length ? !0 : (e.pendingGeometry = null, !1);
	}, pt = (e) => e.pendingGeometry === null && e.turn === null && e.enterFrom <= 0 && (e.labelsShown === e.options.labelsInGlass || e.labelsFrom === 0), mt = () => {
		if (ot = 0, B || V) return;
		let e = !1, t = _.matches ? 40 : 12;
		for (let n of H) n.enterFrom > 0 && Ie >= n.enterFrom ? (n.enterPolls += 1, !yt(n) && n.enterPolls < 12 && (e = !0)) : vt(n) && (n.labelsPolls += 1, yt(n) || (e = !0)), n.pendingGeometry && (n.pendingGeometry.polls += 1), lt(n, t) && (e = !0), pt(n) && H.delete(n);
		e ? ot = requestAnimationFrame(mt) : Fe !== 0 && Ie >= Fe && Re();
	}, _t = () => {
		if (!Z || !Q || Y || it.active || !Q.settled()) return !1;
		for (let e of L.values()) if (e.pendingGeometry || e.turn || s && r.has(e.element)) return !1;
		for (let e of L.values()) if (e.visible && !e.culled && k(e) && e.adapt.shown === null) return !1;
		return !0;
	}, vt = (e) => e.options.steady && e.options.labelsInGlass && !e.labelsShown && e.labelsFrom > 0 && Ie >= e.labelsFrom && e.labelsPolls < Tn && _.matches;
	function yt(e) {
		if (e.enterFrom > 0 && Ie >= e.enterFrom) {
			if (e.canvas.width === 1 && e.canvas.height === 1) return !1;
			e.enterFrom = -1, e.element.removeAttribute("data-lg-fallback"), e.element.setAttribute("data-lg-entered", ""), e.options.labelsInGlass && Q?.invalidate(e.element);
		}
		return !vt(e) && (e.labelsShown !== e.options.labelsInGlass && e.labelsFrom > 0 && Ie >= e.labelsFrom && (e.labelsShown = e.options.labelsInGlass, e.element.toggleAttribute("data-lg-labels", e.labelsShown), e.element.removeAttribute("data-lg-ink")), !0);
	}
	function xt(e) {
		if (l.mark("liquid-glass:first-present"), Ie = e, H.size > 0) for (let t of H) s && t.pendingGeometry && lt(t, Infinity), t.turn && e >= t.turn.frame && (yn(t, t.turn.shown), t.turn = null), !yt(t) && (t.enterPolls < 12 || vt(t)) && !ot && (ot = requestAnimationFrame(mt)), pt(t) && H.delete(t);
		Fe !== 0 && e >= Fe && !ot && Re();
	}
	let wt = (e) => e instanceof Element && (e.hasAttribute("data-lg-canvas") || e.closest("[data-lg-ignore]") !== null), Tt = new MutationObserver((e) => {
		let t = !1, n = !1, r = null, i = !1;
		for (let a = 0; a < e.length; a += 1) {
			let o = e[a], c = o.target, l;
			if (c === r ? l = i : (r = c, l = i = wt(c)), !(l || ee(o))) {
				if (o.attributeName === "data-lg-press" && c instanceof HTMLElement) {
					let e = L.get(c);
					e && (q = !0, e.styleDirty = !0, t = !0);
				} else if (!(o.type === "attributes" && (o.attributeName?.startsWith("data-lg-") ?? !1)) && !(s && o.attributeName === "style" && c instanceof HTMLElement && (c.hasAttribute("data-lg-slider-fill") || c.hasAttribute("data-lg-slider-track")) && zt(o.oldValue, c.getAttribute("style")))) {
					if (t = !0, o.type === "childList") Se += 1, q = !0, n = !0;
					else if (c instanceof HTMLElement) {
						if (o.attributeName === "style" && zt(o.oldValue, c.getAttribute("style"))) continue;
						Se += 1;
						let e = L.get(c);
						e ? (e.cssRadii = null, e.styleDirty = !0) : !n && L.size > 0 && c.childElementCount !== 0 && c.querySelector("[data-lg-surface]") && (q = !0, n = !0);
					} else Se += 1;
				}
			}
		}
		if (t) {
			if (it.hint(), n) for (let e of L.values()) e.styleDirty = !0;
			K = !0, $.requestFrame();
		}
	});
	Tt.observe(i, {
		subtree: !0,
		childList: !0,
		attributes: !0,
		attributeOldValue: !0
	});
	let Dt = [], Ot = typeof ResizeObserver < "u" ? new ResizeObserver((e) => {
		Se += 1;
		for (let t = 0; t < e.length; t += 1) {
			let n = e[t], r = n.target instanceof HTMLElement ? L.get(n.target) : void 0;
			r && (r.cssRadii = null, r.styleDirty = !0, Wt(r, (e) => Dt.push(e)));
		}
		if (Dt.length > 0) {
			for (let e = 0; e < Dt.length; e += 1) Dt[e]();
			Dt.length = 0;
		}
		K = !0, $.requestFrame();
	}) : null;
	Ot?.observe(i);
	let kt = i.getBoundingClientRect().width, At = new MutationObserver(() => {
		let { width: e } = i.getBoundingClientRect();
		e !== kt && Q?.invalidate(), kt = e, Se += 1, K = !0, $.requestFrame();
	});
	for (let e = i.parentElement; e; e = e.parentElement) At.observe(e, { attributes: !0 });
	let jt = new AbortController(), Mt = {
		passive: !0,
		capture: !0,
		signal: jt.signal
	}, Nt = typeof ContentVisibilityAutoStateChangeEvent < "u", Pt = (e) => {
		c(e) || (Nt || (Se += 1), De = performance.now(), K = !0, $.requestFrame());
	}, Ft = () => {
		Se += 1, De = performance.now(), K = !0, $.requestFrame();
	};
	window.addEventListener("scroll", Pt, Mt);
	let It = () => {
		Se += 1;
	};
	for (let e of [
		"contentvisibilityautostatechange",
		"change",
		"focusin",
		"focusout",
		"hashchange",
		"toggle",
		"transitionend",
		"transitioncancel",
		"animationend",
		"animationcancel"
	]) window.addEventListener(e, It, Mt);
	window.addEventListener("resize", Ft, Mt), window.visualViewport?.addEventListener("resize", Ft, Mt), window.visualViewport?.addEventListener("scroll", Pt, Mt), window.addEventListener("touchstart", () => {
		Ee = !0, at.wake();
	}, Mt);
	let Lt = (e) => {
		e.touches.length > 0 || (Ee = !1, at.wake());
	};
	window.addEventListener("touchend", Lt, Mt), window.addEventListener("touchcancel", Lt, Mt);
	let Rt = () => {
		if (v === "auto") {
			for (let e of L.values()) e.element.setAttribute("data-lg-appearance", O(e));
			J = !0, $.requestFrame();
		}
	};
	u.addEventListener?.("change", Rt);
	let Bt = (e, t) => {
		let { size: n } = e;
		return e.options.radius === null ? (e.cssRadii ??= Vt(t ?? getComputedStyle(e.element), n.width, n.height), e.cssRadii) : j(e.options.radius, n);
	}, Ut = (e, t) => {
		let { element: i } = e;
		if (!i.isConnected) {
			e.computedStyle = null, e.visible = !1, e.styleDirty = !0;
			return;
		}
		let a = i.offsetWidth, o = i.offsetHeight;
		if (a <= 0 || o <= 0) {
			e.visible = !1, e.styleDirty = !0;
			return;
		}
		let c = e.computedStyle ??= getComputedStyle(i), l = !e.visible || e.styleDirty || e.visibilityChecked !== Se;
		if (l && (e.visibilityChecked = Se), !Ht(l ? i : Cn, c)) {
			e.visible = !1, e.styleDirty = !0;
			return;
		}
		let u = e.measured;
		e.visible = !0;
		let d = a !== e.size.width || o !== e.size.height;
		d && (e.options.steady && e.placed && vn(e, [
			0,
			e.size.width - a,
			e.size.height - o,
			0
		]), e.size = {
			width: a,
			height: o
		}, e.cssRadii = null, e.styleDirty = !0);
		let f = e.border, p = i.clientLeft, m = i.clientTop;
		(f.left !== p || f.top !== m) && (e.border = {
			left: p,
			top: m
		});
		let h = s ? r.get(i) : void 0, g = e.surfaceParent?.element, v = s && g ? r.get(g) : void 0;
		if (h) e.screen = h;
		else if (v && g) e.screen = n(i.getBoundingClientRect(), g.getBoundingClientRect(), v);
		else {
			let t = i.getBoundingClientRect(), n = e.screen;
			u && t.x === n.x && t.y === n.y && t.width === n.width && t.height === n.height || (e.screen = T(t));
		}
		let y = _.matches || e.options.steady;
		if ((e.styleDirty || e.host === "sibling") && (e.styleDirty = !1, e.host = Xt(c) && c.position !== "sticky" ? "sibling" : "child", e.style = e.host === "sibling" ? c : null, !y)) {
			let t = i.offsetLeft, n = i.offsetTop;
			(t !== e.offset.left || n !== e.offset.top) && (e.offset = {
				left: t,
				top: n
			});
		}
		if (y) {
			let t = i.offsetLeft, n = i.offsetTop;
			d && Wt(e, (e) => Qt.push(e), t, n), (t !== e.offset.left || n !== e.offset.top) && (e.offset = {
				left: t,
				top: n
			});
		}
		let b = e.screen, x = wn + e.reach, S = wn + e.reachY;
		if (e.opacity = b.x + b.width < -x || b.y + b.height < -S || b.x > Ce + x || b.y > we + S ? NaN : h ? 1 : qt(i, t, c), d || !u || e.options.radius === null) {
			let t = Bt(e, c), n = e.radii;
			(d || t[0] !== n[0] || t[1] !== n[1] || t[2] !== n[2] || t[3] !== n[3]) && (e.radii = t, e.shapes = null);
		}
		u || (e.measured = !0, --me);
	}, Wt = (e, t, n, r) => {
		let { canvas: i, cast: a, element: o, offset: s } = e;
		if (!_.matches && !e.options.steady || e.host !== "child" || !e.placed) return;
		let c = n ?? o.offsetLeft, l = r ?? o.offsetTop, u = c - s.left, d = l - s.top;
		(u || d) && (e.offset = {
			left: c,
			top: l
		}, e.options.steady && vn(e, [
			d,
			-u,
			-d,
			u
		]), e.placed = {
			...e.placed,
			box: {
				...e.placed.box,
				left: NaN
			}
		}, t(() => {
			let t = e.pendingGeometry;
			if (t) {
				let e = t.boxes;
				for (let t = 0; t < e.length; t += 1) {
					let n = e[t];
					e[t] = {
						...n,
						box: pn(n.box, -u, -d)
					};
				}
			}
			i.style.left = `${parseFloat(i.style.left) - u}px`, i.style.top = `${parseFloat(i.style.top) - d}px`, a && (a.canvas.style.left = `${parseFloat(a.canvas.style.left) - u}px`, a.canvas.style.top = `${parseFloat(a.canvas.style.top) - d}px`);
		}));
	}, Gt = (e) => {
		let t = e.options.material ?? b, n = O(e), r = Math.round(e.size.width), i = Math.round(e.size.height), a = N(e).rgba, { floating: o, overhang: s, lensHeight: c, shadowLift: l } = e.options, u = o && e.element.hasAttribute("inert") && In(e.element), d = k(e), { mix: f, shown: p, tone: m, labels: h } = e.adapt, g = d ? p : null, _ = d && A(e.adaptParent ?? e), v = e.materialInputs, y = v.kind === t && v.tintAmount === x && v.look === n && v.width === r && v.height === i && ln(v.tint, a) && v.floating === o && v.exiting === u && v.flipping === _ && v.mix === f && (v.levels === g || v.levels !== null && g !== null && v.levels.luma === g.luma && v.levels.contrast === g.contrast && v.levels.bright === g.bright && v.levels.detail === g.detail) && v.tone === m && v.adapts === d && v.labels === h && v.shadowLift === l;
		if (e.material && y) return e.material;
		v.kind = t, v.tintAmount = x, v.look = n, v.width = r, v.height = i, v.tint = a, v.floating = o, v.exiting = u, v.flipping = _, v.mix = f, v.levels = g, v.tone = m, v.adapts = d, v.labels = h, v.shadowLift = l;
		let S = g ? `${g.luma.toFixed(3)},${g.contrast.toFixed(3)},${g.bright.toFixed(3)},${g.detail.toFixed(3)}` : "", C = `${t}|${String(x)}|${n}|${r}|${i}|${a?.join(",") ?? ""}|${o}|${u}|${_ ? f.toFixed(3) : ""}|${S}|${m}|${d ? h.toFixed(3) : ""}|${l.toFixed(3)}`;
		if (!e.material || C !== e.materialKey) {
			let p = (e) => et({
				kind: t,
				appearance: e,
				width: r,
				height: i,
				tint: a,
				floating: o,
				tintAmount: x,
				shadowLift: l
			}), v = _ ? He(p("light"), p("dark"), f) : p(n), y = Ue(v, g, m, d ? h : void 0), b = u ? {
				...y,
				shadow: null
			} : y;
			e.material && un(e.material, b) || (e.material = b), e.materialKey = C, e.options.shadowLift > 0 && (e.lifted = !0);
			let S = Math.ceil(s), w = Math.ceil(e.options.overhangY ?? s), T = ct(jn, c);
			if (e.glassReach = T + S, e.glassReachY = T + w, e.options.bleed !== null) e.reach = e.options.bleed, e.reachY = e.options.bleed;
			else {
				let o = e.lifted ? et({
					kind: t,
					appearance: n,
					width: r,
					height: i,
					tint: a,
					floating: !0,
					tintAmount: x
				}) : v, s = ct(d ? Ue(o, An, m) : o, c);
				e.reach = s + S, e.reachY = s + w;
			}
		}
		return e.material;
	}, Kt = (e) => {
		if (e.shapes) return e.shapes;
		let t = e.options.smoothing, n = [], r = !1;
		if (e.layers.size > 0) for (let i of e.layers.values()) for (let e = 0; e < i.length; e += 1) {
			let a = i[e];
			a.role === "body" && (r = !0), n.push(a.smoothing === void 0 ? {
				...a,
				smoothing: t
			} : a);
		}
		return e.options.body && !r && n.unshift({
			role: "body",
			rect: {
				x: 0,
				y: 0,
				width: e.size.width,
				height: e.size.height
			},
			radii: e.radii,
			smoothing: t,
			lift: 0,
			magnify: 1,
			alpha: 1,
			merge: 0,
			tint: null,
			light: 0
		}), e.shapes = n, n;
	}, Qt = [], nn = 0, fn = 0, gn = null, zn = !1, Wn = 1 / 60, Jn = () => {
		let e = !1;
		for (let t of L.values()) if (E(t)) {
			e = !0;
			break;
		}
		e && !gn ? gn = rn(window, () => $.requestFrame()) : !e && gn && (gn.release(), gn = null);
	}, Yn = !1, Xn = !1, Zn = (e, t) => {
		if (fe.size === 0) return Y = !1, X = !1, !1;
		Xn = it.peek(), Yn = !0;
		let n = !1, r = !1;
		tt = e;
		for (let i = 0; i < Mn.length; i += 1) {
			let a = Mn[i];
			for (let [i, o] of fe) if (o === a) try {
				i(e, t) && (n = !0, o && (r = !0, X = !0));
			} catch (e) {
				console.error(e);
			}
		}
		return tt = NaN, Yn = !1, Y = n, X = r, r;
	}, Qn = (e) => {
		let t = e.surfaceParent;
		return t?.visible && k(t) ? t : null;
	}, $n = /* @__PURE__ */ new Map(), er = /* @__PURE__ */ new Set(), tr = (e, t) => {
		if (er.has(e)) return;
		er.add(e);
		let n = oe.get(e)?.[0];
		e.adaptParent = Qn(e) ?? (n && n !== e ? n : null), e.adaptParent && tr(e.adaptParent, t);
		let r = P(e), i = r.tintTone ?? r.appearance, a = k(e);
		if (!a) (e.adapt.tone !== i || e.adapt.shown) && (e.adapt = {
			...je(r.appearance),
			tone: i,
			labels: +(i === "dark")
		});
		else {
			let n = Ve(e.adapt, r, t, p.matches), i = e.adaptParent?.adapt, a = n.state;
			e.adapt = i && (a.tone !== i.tone || a.mix !== i.mix || a.labels !== i.labels || a.pending !== i.pending || a.pendingFor !== i.pendingFor) ? {
				...a,
				tone: i.tone,
				mix: i.mix,
				labels: i.labels,
				pending: i.pending,
				pendingFor: i.pendingFor
			} : a, n.moving && (Y = !0);
		}
		let o = a ? e.adapt.tone : i, s = a && e.adapt.labels !== +(o === "dark");
		s !== e.fading && (e.fading = s, Qt.push(() => {
			s ? e.element.setAttribute("data-lg-fading", "") : (e.element.removeAttribute("data-lg-fading"), Q?.invalidate(e.element));
		})), o !== e.tone && (e.tone = o, Qt.push(() => {
			e.element.setAttribute("data-lg-tone", o), Q?.invalidate(e.element);
			for (let t of e.toneListeners) t(o);
		}));
	}, nr = 0, rr = () => {
		nr = 0, $.requestFrame();
	}, ir = [
		0,
		0,
		0,
		0
	], ar = (e, t) => {
		if (Wn = t, M += 1, zn = !1, me > 0) {
			$n.clear();
			for (let e of L.values()) e.measured || Ut(e, $n);
			$n.clear();
		}
		let n = X, r = Zn(e, t);
		if (G = !1, V || B || !Z || !Q) return !1;
		if (q) {
			q = !1, J = !0;
			let e = [];
			for (let t of L.keys()) t.isConnected && e.push(t);
			let t = Et(e);
			for (let e of L.values()) {
				e.rank = t.get(e.element) ?? 0;
				let n = e.element.parentElement?.closest("[data-lg-surface]");
				e.surfaceParent = (n instanceof HTMLElement ? L.get(n) : void 0) ?? null;
			}
		}
		if (ge) {
			ge = !1;
			let e = Kn(L.values()), t = e.join();
			t !== _e && (_e = t, Z.prepare(e));
		}
		let i = it.peek() || !(K || n || r) && it.active;
		i && (Se += 1);
		let a = K || n || r || i;
		K = !1;
		let c = $n;
		c.clear();
		let u = !1;
		if (a || me > 0) {
			let e = l.enabled ? performance.now() : -1;
			try {
				for (let e of L.values()) (a || !e.measured) && (Ut(e, c), u = !0);
			} finally {
				e >= 0 && l.tick(y.measure, performance.now() - e);
			}
		} else l.enabled && l.tick(y.measure, 0);
		(u || J) && (J = !1, de(Qn));
		let d = er;
		d.clear();
		for (let e of L.values()) e.visible && tr(e, t);
		ne(), xe = !0;
		try {
			Q.flush();
		} catch (e) {
			return Qt.length = 0, sr(`Could not capture the glass backdrop: ${e instanceof Error ? e.message : String(e)}`), !1;
		} finally {
			xe = !1;
		}
		l.mark("liquid-glass:first-capture");
		let f = Q.scrollDeltas();
		Oe = e, Ae && !qn(f, ke) && (De = e, a || (K = !0, $.requestFrame())), Ae = !1, ke = f;
		let p = [], m = [], h = window.innerWidth, g = window.innerHeight, _ = window.devicePixelRatio || 1;
		(h !== Te.width || g !== Te.height || _ !== Te.dpr) && (Te = {
			width: h,
			height: g,
			dpr: _
		});
		let v = Te;
		if (h !== Ce) for (let e of L.values()) e.room = null, e.cast && (e.cast.room = null);
		Ce = h, we = g;
		let b = o.documentElement, x = L.size > 0 ? b.clientWidth : 0, S = L.size > 0 ? b.clientHeight : 0, C = L.size > 0 && b.scrollWidth - x <= nn + 1, w = L.size > 0 && b.scrollHeight - S <= fn + 1, T = 0, D = 0, O = Infinity;
		for (let t of L.values()) {
			let n = t.element.hasAttribute("data-lg-hidden");
			if (!t.visible || n) {
				(n || t.host === "sibling") && t.canvas.style.display !== "none" && t.turn?.shown !== !1 && (s && n ? (t.turn = {
					shown: !1,
					frame: z + 1
				}, H.add(t)) : Qt.push(() => yn(t, !1)), t.placed = null);
				continue;
			}
			let r = t.surfaceParent, i = s && !!r && r.element.hasAttribute("data-lg-revealing");
			if (i && t.enterFrom === 0) {
				let e = z + 1 - Math.max(Le, r.enterFrom);
				if (r.enterFrom === 0 || e < Ln) continue;
				Le = z + 1;
			}
			let a = Gt(t);
			if (i && t.placed && !t.pendingGeometry && t.sentShapes === t.shapes && (t.sentMaterial === a || t.specular !== null && t.specular.base === a && t.sentMaterial === t.specular.material) && !t.culled && (t.enterFrom === -1 || t.enterFrom > 0 && t.enterPolls < 2)) {
				let e = t.steadyPlace;
				e && e.screen === t.screen && e.size === t.size || (e = t.steadyPlace = {
					id: t.id,
					screen: t.screen,
					size: t.size
				}), m.push(e);
				continue;
			}
			if (E(t)) {
				let e = t.screen, n = sn(t.lightAngle, on(gn?.light ?? {}, e.x + e.width / 2, e.y + e.height / 2), Wn);
				t.lightAngle = n.angle, n.moving && (zn = !0);
				let r = Math.round(n.angle * 1e3) / 1e3, i = t.specular;
				i && i.base === a && i.material.lightAngle === r || (i = t.specular = {
					base: a,
					material: {
						...a,
						lightAngle: r
					}
				}), a = i.material;
			}
			let { reach: l, reachY: u } = t, d = t.size.width > 0 ? t.screen.width / t.size.width : 1, f = t.size.height > 0 ? t.screen.height / t.size.height : 1, h = l, g = u;
			if (t.style?.position !== "fixed") {
				let e = (x - (t.screen.x + t.screen.width)) / (d || 1);
				C && (h = Math.min(l, Math.max(0, Math.floor(e)))), T = Math.max(T, (l - Math.max(0, e)) * d);
				let n = (S - (t.screen.y + t.screen.height)) / (f || 1);
				w && (g = Math.min(u, Math.max(0, Math.floor(n)))), D = Math.max(D, (u - Math.max(0, n)) * f);
			}
			let { host: _, options: y } = t, b = s && _ === "child" && !y.floating && y.bleed === null;
			if (!b && t.cast) {
				let { canvas: e } = t.cast;
				t.cast = null, Qt.push(() => e.remove());
			}
			if (b && !t.cast && y.body && l - t.glassReach >= xn) {
				let e = Jt(o);
				e.style.zIndex = "-2", t.cast = {
					canvas: e,
					bleed: [
						u,
						h,
						g,
						l
					],
					room: null
				}, Z.attach(t.id, e, !0);
			}
			let { cast: k } = t;
			if (k) {
				let e = _n(k.room, u, h, g, l);
				if (k.room = e, e) k.bleed = e;
				else {
					let e = k.bleed;
					(e[0] !== u || e[1] !== h || e[2] !== g || e[3] !== l) && (k.bleed = [
						u,
						h,
						g,
						l
					]);
				}
			}
			let A = Kt(t), j = u, M = h, N = g, ee = l;
			k && (j = Math.min(j, t.glassReachY), M = Math.min(M, t.glassReach), N = Math.min(N, t.glassReachY), ee = Math.min(ee, t.glassReach));
			let te = j, P = M, F = N, ne = ee, re = !0;
			if (b) {
				let n = St(y.lensHeight), r = Math.min(j, n.y), i = Math.min(M, n.x), a = Math.min(N, n.y), o = Math.min(ee, n.x);
				re = j - r < bt.worthPx && M - i < bt.worthPx && N - a < bt.worthPx && ee - o < bt.worthPx || t.watch.wants(A, t.size, k ? 0 : l - t.glassReach, n, e), re || (te = r, P = i, F = a, ne = o);
			}
			let I = _n(t.room, te, P, F, ne);
			t.room = I;
			let ie = I ? I[0] : te, ae = I ? I[1] : P, L = I ? I[2] : F, oe = I ? I[3] : ne, se = t.bleed;
			(ie !== se[0] || ae !== se[1] || L !== se[2] || oe !== se[3]) && (t.bleed = I ?? [
				ie,
				ae,
				L,
				oe
			]);
			let ce = t.placedBleed, le = k?.bleed ?? ce;
			if (ir[0] = Math.max(ie, ce[0], le[0]), ir[1] = Math.max(ae, ce[1], le[1]), ir[2] = Math.max(L, ce[2], le[2]), ir[3] = Math.max(oe, ce[3], le[3]), t.culled = t.pendingGeometry === null && !Yt(t.screen, t.size, ir, A, a.frost, v), t.culled) {
				_ === "sibling" && t.canvas.style.display !== "none" && (Qt.push(() => yn(t, !1)), t.placed = null);
				let e = t.steadyPlace;
				e && e.screen === t.screen && e.size === t.size || (e = t.steadyPlace = {
					id: t.id,
					screen: t.screen,
					size: t.size
				}), m.push(e);
				continue;
			}
			t.enterFrom === 0 && (t.enterFrom = z + 1, H.add(t));
			let ue = y.labelsInGlass && (!y.steady || t.labelsFrom > 0 || Q.settled(t.id));
			ue !== t.labelsShown && !t.labelsFrom && (t.labelsFrom = z + 1, t.labelsPolls = 0, H.add(t)), Number.isNaN(t.opacity) && (t.opacity = qt(t.element, c)), t.placedBleed = t.bleed, re && t.watch.until > e && (O = Math.min(O, t.watch.until));
			let de = A !== t.sentShapes, fe = a !== t.sentMaterial, R = k ? k.bleed : void 0;
			if (de || fe) {
				let e = {
					id: t.id,
					rank: t.rank,
					screen: t.screen,
					size: t.size,
					opacity: t.opacity,
					bleed: t.bleed,
					...R && { cast: R },
					labelsInGlass: ue
				};
				de && (e.shapes = t.sentShapes = A), fe && (e.material = t.sentMaterial = a), t.steadyUpdate = null, p.push(e);
			} else {
				let e = t.steadyUpdate;
				e && e.rank === t.rank && e.screen === t.screen && e.size === t.size && e.opacity === t.opacity && e.bleed === t.bleed && e.cast === R && e.labelsInGlass === ue || (e = t.steadyUpdate = {
					id: t.id,
					rank: t.rank,
					screen: t.screen,
					size: t.size,
					opacity: t.opacity,
					bleed: t.bleed,
					...R && { cast: R },
					labelsInGlass: ue
				}), p.push(e);
			}
			let { canvas: pe, element: B } = t, V = _ === "child" ? -t.border.left : t.offset.left, me = _ === "child" ? -t.border.top : t.offset.top, he = V - oe, U = me - ie, W = t.size.width + oe + ae, G = t.size.height + ie + L, K = 0, q = 0, J = 0, ge = 0;
			if (k) {
				let e = k.bleed;
				K = V - e[3], q = me - e[0], J = t.size.width + e[3] + e[1], ge = t.size.height + e[0] + e[2];
			}
			let _e = t.style ? tn(t.style, t.size, t.bleed) : null, ve = t.placed, Y = ve?.box ?? null, X = Y?.cast ?? null, ye = Y === null || Y.left !== he || Y.top !== U || Y.width !== W || Y.height !== G || k !== null != (X !== null) || k !== null && X !== null && (X.left !== K || X.top !== q || X.width !== J || X.height !== ge), be = _ === "child" ? pe.parentNode !== B || B.firstChild !== pe : pe.nextSibling !== B, xe = k !== null && k.canvas.parentNode !== B;
			if (ye || ve === null || ve.host !== _ || !dn(ve.mirrored, _e) || be || xe) {
				let e = k ? {
					left: K,
					top: q,
					width: J,
					height: ge
				} : null;
				if (xe && e) {
					let n = k.canvas;
					Qt.push(() => {
						mn(n, e), t.canvas.after(n);
					});
				}
				if (ye || ve === null || ve.host !== _ || !dn(ve.mirrored, _e) || be) {
					let n = {
						left: he,
						top: U,
						width: W,
						height: G,
						cast: e
					}, r = pe.style.display !== "none", i = (ve !== null || t.turn?.shown === !1) && !be && r, a = s && !r && !be && t.enterFrom === -1;
					a ? t.turn?.shown || (t.turn = {
						shown: !0,
						frame: z + 1
					}, H.add(t)) : t.turn = null, t.placed = {
						host: _,
						box: n,
						mirrored: _e
					};
					let o = v.dpr;
					Qt.push(() => {
						if (be && (Zt(pe, B, _), _ === "child" && $t(pe)), _e && Object.assign(pe.style, _e), a || yn(t, !0), (i || a) && ye) {
							let e = t.pendingGeometry ??= {
								boxes: [],
								polls: 0
							};
							e.boxes.length >= 12 && e.boxes.shift(), e.boxes.push({
								box: n,
								frame: z,
								pixels: {
									width: Math.min(8192, Math.max(1, Math.ceil(n.width * o))),
									height: Math.min(8192, Math.max(1, Math.ceil(n.height * o)))
								}
							}), H.add(t), ot ||= requestAnimationFrame(mt);
						} else t.pendingGeometry = null, hn(t, n);
					});
				}
			}
		}
		if (nn = T, fn = D, nr &&= (window.clearTimeout(nr), 0), Number.isFinite(O) && (nr = window.setTimeout(rr, Math.max(1, O - e + 1))), z += 1, Z.frame({
			sequence: z,
			time: e,
			viewport: v,
			scroll: f,
			surfaces: p,
			offscreen: m
		}), Qt.length > 0) {
			let e = Qt.splice(0);
			for (let t = 0; t < e.length; t += 1) e[t]();
		}
		return c.clear(), d.clear(), zn && (Y = !0), Pe.length && _t() && (Fe = z), !0;
	}, or = (e) => {
		bn(e), e.element.removeAttribute("data-lg-entered"), e.element.removeAttribute("data-lg-labels"), e.options.body && e.element.setAttribute("data-lg-fallback", "");
	};
	function sr(e) {
		if (!(V || B)) {
			V = e, console.warn(`Liquid Glass is unavailable, surfaces fall back to a translucent background: ${e}`), st(), Q?.destroy(), Q = null, Ke?.(), qe?.(), Z?.dispose(), Z = null;
			for (let e of L.values()) or(e);
			$.requestFrame(), Re();
		}
	}
	let $ = {
		root: i,
		telemetry: l,
		get material() {
			return b;
		},
		get appearance() {
			return D();
		},
		get reducedMotion() {
			return p.matches;
		},
		controllers: s,
		get error() {
			return V;
		},
		addSurface: (t, n = {}) => {
			let r = L.get(t);
			if (r) return r.handle.update(n), r.handle;
			let i = pe++, a = Gn.has(t.style.position) ? null : getComputedStyle(t), s = a !== null && a.position === "static", c = t.style.isolation, l = Jt(o);
			t.prepend(l), s && (t.style.position = "relative"), c || (t.style.isolation = "isolate"), t.setAttribute("data-lg-surface", ""), t.setAttribute("data-lg-appearance", n.appearance ?? D());
			let u = Vn(n.tint ?? null, t, a) ?? n.appearance ?? D();
			t.setAttribute("data-lg-tone", u);
			let d = {
				id: i,
				element: t,
				get size() {
					return f.size;
				},
				get radii() {
					return f.radii;
				},
				get smoothing() {
					return f.options.smoothing;
				},
				get tone() {
					return f.tone;
				},
				onTone(e) {
					return f.toneListeners.add(e), () => {
						f.toneListeners.delete(e);
					};
				},
				setShapes(e, t = "") {
					if (e.length === 0) {
						if (!f.layers.delete(t)) return;
					} else {
						if (f.layers.get(t) === e) return;
						f.layers.set(t, e);
					}
					f.shapes = null, $.requestFrame();
				},
				update(e) {
					let n = f.options, r = !1, i = !1, a = !1;
					if ("radius" in e) {
						let t = e.radius ?? null;
						Nn(t, n.radius) || (n.radius = t, f.cssRadii = null, f.styleDirty = !0, f.measured && (f.measured = !1, me += 1), a = !0, r = !0);
					}
					if ("smoothing" in e) {
						let t = cn(e.smoothing);
						t !== n.smoothing && (n.smoothing = t, a = !0, r = !0);
					}
					if ("material" in e) {
						let t = e.material ?? null;
						t !== n.material && (n.material = t, i = !0, J = !0, r = !0);
					}
					if ("tint" in e) {
						let t = e.tint ?? null;
						t !== n.tint && (n.tint = t, i = !0, J = !0, r = !0);
					}
					if ("bleed" in e) {
						let t = e.bleed ?? null;
						t !== n.bleed && (n.bleed = t, i = !0, r = !0);
					}
					if ("overhang" in e) {
						let t = e.overhang ?? 0;
						t !== n.overhang && (n.overhang = t, i = !0, r = !0);
					}
					if ("overhangY" in e && e.overhangY !== n.overhangY && (n.overhangY = e.overhangY, i = !0, r = !0), "lensHeight" in e) {
						let t = e.lensHeight ?? 0;
						t !== n.lensHeight && (n.lensHeight = t, ge = !0, i = !0, r = !0);
					}
					if ("floating" in e) {
						let t = e.floating ?? !1;
						t !== n.floating && (n.floating = t, i = !0, J = !0, r = !0);
					}
					if ("appearance" in e) {
						let a = e.appearance ?? null;
						a !== n.appearance && (n.appearance = a, t.setAttribute("data-lg-appearance", O(f)), i = !0, J = !0, r = !0);
					}
					if ("body" in e) {
						let i = e.body ?? !0;
						i !== n.body && (n.body = i, ge = !0, a = !0, J = !0, r = !0, t.toggleAttribute("data-lg-fallback", n.body && (!!V || f.enterFrom !== -1 && Rn(t, !0))), Q?.invalidate(t));
					}
					if ("adaptive" in e) {
						let t = e.adaptive ?? null;
						t !== n.adaptive && (n.adaptive = t, i = !0, J = !0, r = !0);
					}
					if ("shadowLift" in e) {
						let t = e.shadowLift ?? 0;
						t !== n.shadowLift && (n.shadowLift = t, r = !0);
					}
					if ("steady" in e) {
						let t = e.steady ?? !1;
						t !== n.steady && (n.steady = t, r = !0);
					}
					if ("specular" in e) {
						let t = e.specular ?? null;
						t !== n.specular && (n.specular = t, Jn(), r = !0);
					}
					if ("labelsInGlass" in e) {
						let i = e.labelsInGlass ?? !1;
						i !== n.labelsInGlass && (n.labelsInGlass = i, f.labelsFrom = 0, (!n.steady || n.labelsInGlass) && (f.labelsShown = !1, t.removeAttribute("data-lg-labels")), t.toggleAttribute("data-lg-ink", n.labelsInGlass && (_.matches || n.steady)), Q?.invalidate(t), r = !0);
					}
					r && (i && (f.material = null), a && (f.shapes = null), $.requestFrame());
				},
				remove() {
					if (L.has(t)) {
						L.delete(t), f.measured || --me, H.delete(f), ge = !0, Jn(), Je.delete(i), f.toneListeners.clear(), f.computedStyle = null, Ot?.unobserve(t), !V && !B && Z?.detach(i), bn(f), c || (t.style.isolation = ""), s && (t.style.position = "");
						for (let e of [
							"data-lg-surface",
							"data-lg-labels",
							"data-lg-ink",
							"data-lg-entered",
							"data-lg-fallback",
							"data-lg-appearance",
							"data-lg-tone",
							"data-lg-fading"
						]) t.removeAttribute(e);
						q = !0, B || Q?.invalidate(t), $.requestFrame();
					}
				}
			}, f = {
				id: i,
				element: t,
				canvas: l,
				options: {
					radius: n.radius ?? null,
					smoothing: cn(n.smoothing),
					material: n.material ?? null,
					tint: n.tint ?? null,
					labelsInGlass: n.labelsInGlass ?? !1,
					bleed: n.bleed ?? null,
					overhang: n.overhang ?? 0,
					overhangY: n.overhangY,
					lensHeight: n.lensHeight ?? 0,
					floating: n.floating ?? !1,
					appearance: n.appearance ?? null,
					body: n.body ?? !0,
					adaptive: n.adaptive ?? null,
					shadowLift: n.shadowLift ?? 0,
					steady: n.steady ?? !1,
					specular: n.specular ?? null
				},
				lightAngle: an,
				specular: null,
				sentMaterial: null,
				sentShapes: null,
				steadyUpdate: null,
				steadyPlace: null,
				lifted: n.liftable ?? !1,
				adapt: {
					...je(n.appearance ?? D()),
					tone: u,
					labels: +(u === "dark")
				},
				tone: u,
				adaptParent: null,
				fading: !1,
				toneListeners: /* @__PURE__ */ new Set(),
				layers: /* @__PURE__ */ new Map(),
				shapes: null,
				cssRadii: null,
				styleDirty: !0,
				surfaceParent: null,
				radii: e({
					width: 0,
					height: 0
				}),
				size: {
					width: 0,
					height: 0
				},
				border: {
					left: 0,
					top: 0
				},
				screen: {
					x: 0,
					y: 0,
					width: 0,
					height: 0
				},
				opacity: 1,
				visible: !1,
				culled: !1,
				measured: !1,
				material: null,
				materialKey: "",
				materialInputs: {
					kind: null,
					tintAmount: void 0,
					look: null,
					width: NaN,
					height: NaN,
					tint: null,
					floating: !1,
					exiting: !1,
					flipping: !1,
					mix: NaN,
					levels: null,
					tone: null,
					adapts: !1,
					labels: NaN,
					shadowLift: NaN
				},
				tintCache: {
					raw: null,
					dynamic: !1,
					rgba: null,
					tone: null,
					frame: -1
				},
				reach: 0,
				reachY: 0,
				glassReach: 0,
				glassReachY: 0,
				bleed: [
					0,
					0,
					0,
					0
				],
				placedBleed: [
					0,
					0,
					0,
					0
				],
				room: null,
				cast: null,
				watch: Ct(),
				turn: null,
				host: "child",
				offset: {
					left: 0,
					top: 0
				},
				style: null,
				computedStyle: a,
				visibilityChecked: -1,
				placed: null,
				pendingGeometry: null,
				enterFrom: 0,
				enterPolls: 0,
				labelsShown: !1,
				labelsFrom: 0,
				labelsPolls: 0,
				rank: 0,
				handle: d
			};
			return L.set(t, f), me += 1, Jn(), Je.set(i, f), Ot?.observe(t, { box: "border-box" }), q = !0, ge = !0, V ? or(f) : (Rn(t, f.options.body) && t.setAttribute("data-lg-fallback", ""), Z?.attach(i, l), Q?.invalidate(t)), $.requestFrame(), Z && Q && Qe(), d;
		},
		surfaceOf(e) {
			return e instanceof HTMLElement ? L.get(e)?.handle ?? null : null;
		},
		animate(e, t) {
			return fe.set(e, t?.movesLayout ?? !0), $.requestFrame(), () => {
				fe.delete(e);
			};
		},
		addSource(e) {
			if (Q) return Q.addSource(e);
			if (B || V) return () => {};
			let t = {
				element: e,
				stop: null
			};
			return Ge.add(t), () => {
				Ge.delete(t), t.stop?.();
			};
		},
		invalidate(e) {
			s && e instanceof HTMLElement && L.has(e) && (K = !0), Q?.invalidate(e), $.requestFrame();
		},
		requestFrame() {
			B || (G = !0, at.wake());
		},
		get layoutChanged() {
			return K || X || (Yn ? Xn : it.peek());
		},
		frameOf(e) {
			let t = L.get(e)?.pendingGeometry;
			return {
				next: z + 1,
				shown: t ? -1 : Ie
			};
		},
		glide(e, t, n) {
			p.matches && $e !== h ? ($e.set(e, null, 0), h.set(e, t, 0)) : $e.set(e, t, Number.isNaN(tt) ? performance.now() : tt, n);
		},
		drawn() {
			return B || V ? Promise.resolve() : new Promise((e) => {
				Pe.push(e), z > 0 && Ie >= z && _t() ? Re() : $.requestFrame();
			});
		},
		configure(e) {
			let t = !1, n = !1, r = !1;
			if (e.material !== void 0 && e.material !== b && (b = e.material, t = !0, r = !0), "tintAmount" in e && e.tintAmount !== x && (x = e.tintAmount, t = !0, r = !0), e.appearance !== void 0 && e.appearance !== v && (v = e.appearance, n = !0, t = !0, r = !0), e.telemetry !== void 0 && e.telemetry !== l.enabled && l.setEnabled(e.telemetry), e.adaptive !== void 0 && e.adaptive !== C && (C = e.adaptive, t = !0, r = !0), e.specular !== void 0 && e.specular !== w && (w = e.specular, Jn(), r = !0), t || n) {
				for (let e of L.values()) t && (e.material = null), n && e.element.setAttribute("data-lg-appearance", O(e));
				J = !0;
			}
			"backdrop" in e && e.backdrop !== S && (S = e.backdrop, ne(!0), r = !0), r && $.requestFrame();
		},
		createDragPad(e, t) {
			return s ? ht(e, t, {
				addSampler(e) {
					return R.add(e), () => R.delete(e);
				},
				wake: () => at.wake(),
				telemetry: l
			}) : null;
		},
		destroy() {
			if (!B) {
				B = !0, window.clearTimeout(nr), st(), Re();
				for (let e of L.values()) e.handle.remove();
				at.destroy(), V || Q?.destroy(), Ke?.(), qe?.(), Z?.dispose(), Tt.disconnect(), At.disconnect(), Ot?.disconnect(), it.destroy(), jt.abort(), u.removeEventListener?.("change", Rt), nt?.remove(), rt?.destroy(), $e.destroy(), fe.clear(), R.clear(), Ge.clear(), re.length = 0, I = null, oe.clear(), Qt.length = 0, Dt.length = 0, $n.clear(), er.clear(), H.clear(), he.clear(), U.clear(), me = 0, Je.clear();
			}
		}
	};
	return at.wake(), Hn ? Xe(Hn.createRenderClient, Hn.createCapture) : Promise.all([import("./client-BFFdkqgf.js"), import("./capture-D6WazkpD.js")]).then(([e, t]) => {
		Un(e.createRenderClient, t.createCapture), Xe(e.createRenderClient, t.createCapture);
	}, (e) => sr(`The glass engine failed to load: ${e instanceof Error ? e.message : String(e)}`)), $;
}
var Gn = /* @__PURE__ */ new Set([
	"relative",
	"absolute",
	"fixed",
	"sticky"
]);
function Kn(e) {
	let t = !1, n = !1;
	for (let { options: r } of e) r.lensHeight > 0 && (r.body ? n = !0 : t = !0);
	let r = [];
	return t && r.push("thumb"), n && r.push("lens"), r;
}
function qn(e, t) {
	if (e.length !== t.length) return !1;
	for (let n = 0; n < e.length; n += 1) if (e[n] !== t[n]) return !1;
	return !0;
}
// src/motion/shape.ts
function Jn(e, t, n, r) {
	let i = {
		role: e,
		rect: t,
		radii: n,
		lift: r?.lift ?? 0,
		magnify: r?.magnify ?? 1,
		alpha: r?.alpha ?? 1,
		merge: r?.merge ?? 0,
		tint: r?.tint ?? null,
		light: r?.light ?? 0
	};
	return r && (r.expansion !== void 0 && (i.expansion = r.expansion), r.stretchLabels && (i.stretchLabels = !0), r.selectionColor && (i.selectionColor = r.selectionColor), r.selectionLens && (i.selectionLens = r.selectionLens), r.smoothing !== void 0 && (i.smoothing = r.smoothing)), i;
}
function Yn(e, t, n = .001) {
	if (e.length !== t.length) return !1;
	for (let r = 0; r < e.length; r += 1) {
		let i = e[r], a = t[r];
		if (!i || !a || i.role !== a.role || i.tint !== a.tint || i.selectionColor !== a.selectionColor || i.selectionLens !== a.selectionLens || i.stretchLabels !== a.stretchLabels || i.taperMerge !== a.taperMerge || i.smoothing !== a.smoothing || Math.abs(i.rect.x - a.rect.x) > n || Math.abs(i.rect.y - a.rect.y) > n || Math.abs(i.rect.width - a.rect.width) > n || Math.abs(i.rect.height - a.rect.height) > n || Math.abs(i.radii[0] - a.radii[0]) > n || Math.abs(i.radii[1] - a.radii[1]) > n || Math.abs(i.radii[2] - a.radii[2]) > n || Math.abs(i.radii[3] - a.radii[3]) > n || Math.abs(i.lift - a.lift) > n || Math.abs((i.expansion ?? i.lift) - (a.expansion ?? a.lift)) > n || Math.abs(i.magnify - a.magnify) > n || Math.abs(i.alpha - a.alpha) > n || Math.abs(i.merge - a.merge) > n || Math.abs(i.light - a.light) > n) return !1;
	}
	return !0;
}
// src/motion/press.ts
var Xn = {
	response: .1,
	dampingRatio: 1
}, Zn = {
	response: .5,
	dampingRatio: 1
};
function Qn(e, t, n, r, i) {
	let a = e - t, o = S(e, 0, n) - S(t, 0, n);
	return Math.sign(a) * Math.min(r / Math.max(1, n), (Math.abs(a) - .75 * Math.abs(o)) / i);
}
function $n(e, t) {
	Math.abs(e.value - e.target) * t < .01 && Math.abs(e.velocity) * t < .2 && i(e, e.target);
}
function er(e, t) {
	let n = Math.max(e, t), r = n < 120, i = r ? 0 : S((Math.min(e, t) - 44) / 116, 0, 1), a = r ? 0 : S((n - 44) / 116, 0, 1);
	return {
		scale: n > 0 ? 1 + (16 - 12 * i) / n : 1,
		threshold: r ? 2e3 : 6e3 + 18e3 * i,
		tracking: {
			response: .262 + .052 * a,
			dampingRatio: .625
		},
		release: {
			response: .4 - .04 * a,
			dampingRatio: .375 + .225 * a
		}
	};
}
function tr(e, t = 0) {
	return er(e, t).scale;
}
function nr(e, t, n, r) {
	let { scale: i, threshold: a } = er(e, t), o = (e) => Math.min(te.pullLimit / Math.max(1, e), r / a), s = o(t), c = 1 + 1.25 * (i - 1 + s) + .25 * o(e);
	return (n + 1.25 * s * t) * c;
}
function rr(e = {}) {
	let t = 0, n = 0, r = er(t, n), a = !1, s = !1, c = 0, d = 0, f = 0, p = E(1), m = E(), h = E(), g = E(), _ = E(), v = [
		p,
		m,
		h,
		g,
		_
	], y = e.pullLimit ?? te.pullLimit, b = () => e.reducedMotion?.() ?? !1;
	function x(i, a = c, s = d) {
		let l = i ? r.tracking : r.release, u = Qn(a, c, t, y, r.threshold), f = Qn(s, d, n, y, r.threshold);
		o(p, i ? e.scale ?? r.scale : 1, l), o(m, u * t, l), o(h, f * n, l), o(g, Math.abs(u) - Math.abs(f), l), o(_, Number(i), i ? Xn : Zn);
	}
	return {
		get pressed() {
			return a;
		},
		get revision() {
			return f;
		},
		save() {
			let e = u(v), t = s;
			return () => {
				e(), s = t;
			};
		},
		size(e, i) {
			(t !== e || n !== i) && (f += 1, t = e, n = i, r = er(e, i), a && x(!0));
		},
		press(e) {
			f += 1, c = e ? e.x : t / 2, d = e ? e.y : n / 2, s = !1, a = !0, x(!0);
		},
		move(e) {
			a && !b() && (f += 1, x(!0, e.x, e.y));
		},
		release() {
			a && (f += 1, a = !1, (s || b()) && x(!1));
		},
		advance(e) {
			if (b() ? (i(p, 1), i(m, 0), i(h, 0), i(g, 0), i(_, Number(a))) : (l(p, e), l(m, e), l(h, e), l(g, e), l(_, e), !s && e > 0 && (s = !0, !a && _.target && x(!1))), !a && s) {
				let e = Math.max(t, n);
				$n(m, 1), $n(h, 1), $n(p, e), $n(g, e);
			}
			let r = p.value, o = Math.max(.01, r + g.value), c = Math.max(.01, r - g.value), u = t * o, d = n * c, f = {
				x: t / 2 + m.value * o - u / 2,
				y: n / 2 + h.value * c - d / 2,
				width: u,
				height: d
			}, v = Math.min(t, n);
			return {
				body: f,
				scale: r,
				radiusScale: v > 0 ? Math.min(u, d) / v : 1,
				light: _.value,
				moving: p.active || m.active || h.active || g.active || _.active
			};
		}
	};
}
var ir = (e, t) => [Jn("body", e.body, k(x(t, e.radiusScale ?? e.scale), e.body), {
	light: e.light,
	stretchLabels: !0
})];
// src/motion/deform.ts
function ar(e, t, n) {
	let r = S(e, t, n), i = (n - t) / 3;
	return i > 0 ? r + i * Math.tanh(.55 * (e - r) / i) : r;
}
function or() {
	let e = E(1), t = E(1), n = E(), r = [
		e,
		t,
		n
	], a = null, s = 0, c = 0, d = !1, f = 0, p = -1, m = {
		response: .444,
		dampingRatio: .56
	};
	function h() {
		a = null, d = !1, s = c = f = 0, i(e, 1), i(t, 1), i(n, 0);
	}
	function g(r, i, u, g) {
		if (u <= 0 || g <= 0) return h();
		f += r;
		let _ = i + n.value * e.value;
		if (a === null || f > .05 + 1e-9) d = !1, a = _, s = c = f = 0;
		else if (f >= .4 / 120) {
			let e = a + .3 * (_ - a), t = d ? .3 : 1, n = s + t * ((e - a) / f - s), r = (Math.abs(n) - Math.abs(s)) / f;
			c += t * (r - c), s = n, a = e, d = !0, f = 0;
		}
		l(e, r), l(t, r), l(n, r);
		let v = S((Math.min(u, g) - 37) / 33, 0, 1), y = 10 + 90 * v, b = .9 - .15 * v, x = 1.1 + .05 * v, C = Math.abs(c) < .001 ? 0 : c / (2e3 + 500 * v), w = Math.min(x, 1 + y / u), T = Math.max(b, 1 - y / g), E = ar(1 + C * (w - 1), Math.max(b, 1 - y / u), w), D = ar(1 + C * (T - 1), T, Math.min(x, 1 + y / g)), O = (1 - E) * u / 2 * (s < -.001 ? -1 : 1);
		v !== p && (p = v, m = {
			response: .444 + .056 * v,
			dampingRatio: .56 + .34 * v
		}), (e.target !== E || e.active) && o(e, E, m), (t.target !== D || t.active) && o(t, D, m), (n.target !== O || n.active) && o(n, O, m);
	}
	return {
		advance: g,
		reset: h,
		save() {
			let e = u(r), t = {
				position: a,
				velocity: s,
				acceleration: c,
				sampled: d,
				elapsed: f
			};
			return () => {
				e(), {position: a, velocity: s, acceleration: c, sampled: d, elapsed: f} = t;
			};
		},
		get sx() {
			return e.value;
		},
		get sy() {
			return t.value;
		},
		get offset() {
			return n.value * e.value;
		},
		get moving() {
			return e.active || t.active || n.active;
		}
	};
}
// src/motion/selection.ts
function sr(e, t, n) {
	let r = e[t];
	if (r && n >= r.x && n < r.x + r.width) return t;
	for (let t = 0; t < e.length; t += 1) {
		let r = e[t];
		if (n >= r.x && n < r.x + r.width) return t;
	}
	return -1;
}
// src/motion/lens.ts
function $(e, t, n = {}) {
	let r = e, a = () => n.reducedMotion?.() ?? !1, s = n.profile === "segmented", c = O(!1), u = or(), d = rr(n);
	d.size(r.bar.width, r.bar.height);
	let f = s ? 24 : 16, p = (e) => {
		let t = r.segments[S(e, 0, Math.max(0, r.segments.length - 1))];
		return t ? t.x + t.width / 2 : r.bar.x + r.bar.width / 2;
	}, m = !1, h = 0, g = 0, _ = () => {
		let e = r.segments.length;
		m = e > 1 && p(0) > p(e - 1), h = p(m ? e - 1 : 0), g = p(m ? 0 : e - 1);
	};
	_();
	let v = {
		width: 0,
		height: 0,
		y: 0
	}, y = (e) => {
		let t = r.segments, n = t.length;
		if (n === 0) return v.width = r.bar.height, v.height = r.bar.height, v.y = r.bar.y + r.bar.height / 2, v;
		let i = t[m ? n - 1 : 0], a = i.x + i.width / 2, o = i.width, s = i.height, c = i.y + i.height / 2;
		if (e <= a || n === 1) return v.width = o, v.height = s, v.y = c, v;
		for (let r = 1; r < n; r += 1) {
			let i = t[m ? n - 1 - r : r], l = i.x + i.width / 2, u = i.width, d = i.height, f = i.y + i.height / 2;
			if (e <= l) {
				let t = l > a ? (e - a) / (l - a) : 0;
				return v.width = o + (u - o) * t, v.height = s + (d - s) * t, v.y = c + (f - c) * t, v;
			}
			a = l, o = u, s = d, c = f;
		}
		return v.width = o, v.height = s, v.y = c, v;
	}, x = E(p(t)), C = E(y(x.value).width), T = {
		index: null,
		alpha: E(),
		x: E(x.value)
	}, D = null, k = !1;
	function A(e, t, n, s = !0) {
		let c = r.segments[e]?.width ?? C.value;
		!s || a() ? (i(x, t), i(C, c)) : ((x.target !== t || x.active) && o(x, t, n), C.target !== c && o(C, c, P.size));
	}
	function j(e) {
		if (!s) return sr(r.segments, t, e);
		let n = t, i = Infinity, a = r.segments;
		for (let t = 0; t < a.length; t += 1) {
			let r = a[t], o = Math.max(r.x - e, e - r.x - r.width);
			o < i && (n = t, i = o);
		}
		return n;
	}
	let M = () => {
		let e = T.index;
		return !s || e === null || D || c.progress > .001 || e === t || e < 0 || e >= r.segments.length || r.disabled?.[e] ? null : e;
	}, N = (e) => {
		let { alpha: t, x: n } = T, r = M();
		if (r !== null) {
			let e = p(r);
			a() || t.value <= .001 ? i(n, e) : n.target !== e && o(n, e, b.slide);
		}
		let s = r === null ? 0 : 1;
		a() ? i(t, s) : t.target !== s && o(t, s, b.fade), l(t, e), l(n, e);
	};
	return {
		get selected() {
			return t;
		},
		get touching() {
			return !!D;
		},
		get dragging() {
			return D?.dragged ?? !1;
		},
		layout(e) {
			r = e, _(), d.size(e.bar.width, e.bar.height), t = S(t, 0, Math.max(0, e.segments.length - 1)), D && !e.segments[D.index] && (D = null, d.release(), c.reset(!1), u.reset()), D || A(t, p(t), P.settle, x.active || C.active);
		},
		hover(e) {
			T.index = e;
		},
		press(e, n, o = performance.now()) {
			!r.disabled?.[e] && r.segments[e] && (k = !1, D = {
				index: e,
				origin: n.x,
				highlighted: e,
				dragged: !1
			}, i(T.alpha, 0), !s && !a() && d.press({
				x: n.x - r.bar.x,
				y: n.y - r.bar.y
			}), (!s || t === e || a()) && (A(e, p(e), P.settle), a() || c.press(o)));
		},
		move(e) {
			if (!D) return;
			let { bar: n } = r, i = e.x - D.origin, o = j(e.x);
			if (s && D.index !== t && (e.x < n.x - 70 || e.x >= n.x + n.width + 70 || e.y < n.y - 70 || e.y >= n.y + n.height + 70)) {
				D.highlighted = -1;
				return;
			}
			if (o >= 0 && (D.highlighted = o), s && D.index !== t && !a() || (!s && !a() && d.move({
				x: e.x - n.x,
				y: e.y - n.y
			}), i === 0 && !D.dragged)) return;
			D.dragged = !0;
			let c = p(D.index) + i, l = S(c, h, g), u = C.target / 2, f = s ? l + (h === g || a() ? 0 : w(c - l, 12)) : S(c, n.x + u, Math.max(n.x + u, n.x + n.width - u));
			A(D.highlighted, f, P.follow);
		},
		release(e, n = performance.now()) {
			if (!D) return t;
			let { highlighted: i } = D;
			return D = null, s || d.release(), e && !r.disabled?.[i] && r.segments[i] && (s && t !== i && !c.raised && !a() && c.press(n), t = i), A(t, p(t), P.settle), k = !s && c.raised && Math.abs(x.value - x.target) >= P.releaseDistance, k || c.release(n), t;
		},
		select(e, n = !0) {
			D || (t = e, A(e, p(e), P.settle, n), (!n || a()) && (k = !1, c.reset(!1), u.reset()));
		},
		advance(e, n) {
			a() && (k = !1, c.reset(!1), i(x, x.target), i(C, C.target)), l(x, e), l(C, e), k && Math.abs(x.value - x.target) < P.releaseDistance && (k = !1, c.release(n)), c.advance(n), N(e);
			let o = r.bar, p = s ? null : d.advance(e), m = p ? {
				...p.body,
				x: o.x + p.body.x,
				y: o.y + p.body.y
			} : o, h = o.width ? m.width / o.width : 1, g = o.height ? m.height / o.height : 1, _ = y(x.value), v = _.height, b = _.y, w = +!!c.raised;
			c.raised || c.moving ? u.advance(e, m.x + (x.value - o.x) * h, C.target + f * w, v + 16 * w) : u.reset();
			let E = (C.value + f * c.expansion) * u.sx * h, D = (v + 16 * c.expansion) * u.sy * g, O = {
				x: m.x + (x.value - o.x + u.offset) * h - E / 2,
				y: m.y + (b - o.y) * g - D / 2,
				width: E,
				height: D
			}, A = c.progress, j = S(T.alpha.value, 0, 1), M = null;
			if (j > .001) {
				let e = y(T.x.value);
				M = {
					x: T.x.value - e.width / 2,
					y: e.y - e.height / 2,
					width: e.width,
					height: e.height
				};
			}
			return {
				bar: m,
				barLight: p?.light ?? 0,
				pill: O,
				lens: O,
				pillAlpha: 1 - A < 1 / 512 ? 0 : 1 - A,
				lensAlpha: A < 1 / 512 ? 0 : Math.min(1, 4 * A),
				lift: A,
				expansion: c.expansion,
				magnify: 1 + (s ? .19 : .16) * c.expansion,
				hoverPill: M,
				hoverAlpha: j,
				selected: t,
				moving: !!p?.moving || x.active || C.active || c.moving || u.moving || k || T.alpha.active || T.x.active
			};
		}
	};
}
function cr(e, t) {
	let n = t.bar === "capsule" ? j("capsule", e.bar) : k(x(j(t.bar, t.restBar), Math.min(e.bar.width, e.bar.height) / Math.max(1, Math.min(t.restBar.width, t.restBar.height))), e.bar), r = [Jn("body", e.bar, n, {
		light: t.tabBar ? 0 : e.barLight,
		selectionColor: t.selectionColor
	})];
	return e.hoverPill && e.hoverAlpha > .001 && r.push(Jn("pill", e.hoverPill, lr(e.bar, e.hoverPill, n, t.segment), { alpha: e.hoverAlpha * b.ink })), e.pillAlpha > .001 && r.push(Jn("pill", e.pill, lr(e.bar, e.pill, n, t.segment), { alpha: e.pillAlpha })), e.lensAlpha > .001 && r.push(Jn("lens", e.lens, j("capsule", e.lens), {
		alpha: e.lensAlpha,
		lift: e.lift,
		expansion: e.expansion,
		magnify: e.magnify,
		selectionLens: t.tabBar ? "tab" : "segment"
	})), r;
}
function lr(e, t, n, r) {
	if (r !== null) return j(r, t);
	let i = Math.max(0, Math.min(t.y - e.y, e.y + e.height - t.y - t.height)), a = Math.min(t.width, t.height) / 2;
	return [
		Math.min(a, Math.max(0, n[0] - i)),
		Math.min(a, Math.max(0, n[1] - i)),
		Math.min(a, Math.max(0, n[2] - i)),
		Math.min(a, Math.max(0, n[3] - i))
	];
}
function ur(e, t, n = Infinity) {
	let r = e.bar, i = t === "tabBar", a = r.y + r.height / 2, o = 0, s = 0, c = r.height / 2;
	for (let t = 0; t < e.segments.length; t += 1) {
		let n = e.segments[t];
		n.height > o && (o = n.height), n.width > s && (s = n.width);
		let r = Math.abs(n.y + n.height / 2 - a) + (n.height + 16) * .7;
		r > c && (c = r);
	}
	let l = o + 16;
	i && (c = nr(r.width, r.height, c, n));
	let u = s + (i ? 16 : 24), d = Math.max((l * 1.4 - r.height) / 2, u * .26 + 12);
	return {
		lensHeight: Math.ceil(l),
		overhangY: Math.ceil(c - r.height / 2),
		overhang: Math.ceil(d + (i ? 66 : 12))
	};
}
// src/motion/highlight.ts
function dr(e, t) {
	let n = e.target - e.value;
	return e.velocity * n <= 0 ? 0 : Math.sign(n) * Math.min(Math.abs(n), Math.abs(e.velocity) * N.leadSeconds, t * N.maxLead);
}
function fr(e = {}) {
	let t = E(), n = E(), r = E(), a = E(), s = E(0), c, u = !1, d = (e, s) => {
		s ? (o(t, e.x, N.slide), o(n, e.y, N.slide), o(r, e.width, N.slide), o(a, e.height, N.slide)) : (i(t, e.x), i(n, e.y), i(r, e.width), i(a, e.height));
	};
	return {
		target(l, f) {
			if (!l) {
				u && o(s, 0, N.fade), u = !1, c = void 0;
				return;
			}
			let p = e.reducedMotion?.() ?? !1;
			if (s.value < .01 && !u) d(l, !1);
			else if (f !== void 0 && f === c) {
				let e = l.x - t.target, s = l.y - n.target;
				(e !== 0 || s !== 0 || l.width !== r.target || l.height !== a.target) && (t.value += e, n.value += s, t.target = l.x, n.target = l.y, t.active || i(t, l.x), n.active || i(n, l.y), o(r, l.width, N.slide), o(a, l.height, N.slide), p && d(l, !1));
			} else d(l, !p);
			c = f, u || o(s, 1, N.fade), u = !0;
		},
		advance(e) {
			let i = l(t, e);
			i = l(n, e) || i, i = l(r, e) || i, i = l(a, e) || i, i = l(s, e) || i;
			let o = dr(t, r.value), c = dr(n, a.value);
			return {
				rect: {
					x: t.value + Math.min(o, 0),
					y: n.value + Math.min(c, 0),
					width: r.value + Math.abs(o),
					height: a.value + Math.abs(c)
				},
				alpha: Math.max(0, Math.min(1, s.value)),
				moving: i
			};
		}
	};
}
var pr = (e, t, n = null, r = null) => {
	if (e.alpha <= .001) return [];
	let i = j(t, e.rect), a = r ? M(e.rect, r.size, r.radii, i) : i;
	return [Jn("pill", e.rect, a, {
		alpha: e.alpha,
		tint: n
	})];
}, mr = {
	width: 37,
	height: 24
};
function hr(e = {}) {
	let t = O(!0), n = or(), r = !1;
	return {
		get pressed() {
			return r;
		},
		save() {
			let e = [t.save(), n.save()];
			return () => {
				for (let t of e) t();
			};
		},
		press(e) {
			r || (r = !0, t.press(e));
		},
		release(e) {
			r && (r = !1, t.release(e));
		},
		advance(i, a, o, s = mr) {
			let c = e.reducedMotion?.() ?? !1;
			if (c ? t.reset(r) : t.advance(a), c || !t.raised && !t.moving) n.reset();
			else {
				let r = e.kind === "slider";
				n.advance(i, o, s.width * (t.raised ? r ? 1.55 : 58 / 37 : 1), s.height * (t.raised ? r ? 1.55 : 115 / 72 : 1));
			}
			let l = {
				progress: t.progress,
				stretch: n.sx - 1,
				moving: t.moving || n.moving
			};
			return t.expansion !== t.progress && (l.expansion = t.expansion), (n.sy !== 1 || n.sx !== 1) && (l.crossScale = n.sy), n.offset !== 0 && (l.lensOffset = n.offset), l;
		}
	};
}
function gr(e, t, n = !1, r = "switch") {
	let i = n ? e.height : e.width, a = n ? e.width : e.height, o = t.lensOffset ?? 0, s = t.expansion ?? t.progress, c = (r === "slider" ? .275 : 10.5 / 37) * i * s, l = (r === "slider" ? .275 : 43 / 144) * a * s, u = n ? {
		x: -l,
		y: o - c,
		width: e.width + l * 2,
		height: e.height + c * 2
	} : {
		x: o - c,
		y: -l,
		width: e.width + c * 2,
		height: e.height + l * 2
	}, d = 1 + t.stretch, f = t.crossScale ?? 1 / d;
	return n ? D(u, f, d) : D(u, d, f);
}
function _r(e, t, n = !1, r = "switch") {
	if (t.progress <= .001) return [];
	let i = gr(e, t, n, r);
	return [Jn(r === "slider" ? "slider" : "thumb", i, j("capsule", i), {
		alpha: Math.min(1, t.progress),
		lift: t.progress,
		expansion: r === "switch" ? t.expansion : void 0
	})];
}
// src/motion/switch.ts
function vr(e, n = {}) {
	let r = {
		width: 0,
		travel: 0,
		rtl: !1
	}, a = e, s = E(+!!e), c = hr(n), d = E(Number(e)), f = null, p = () => n.reducedMotion?.() ?? !1, m = 0;
	function h(e) {
		s.target !== e && (m += 1), p() ? i(s, e) : s.target !== e && o(s, e, t.travel);
	}
	function g(e) {
		d.target !== Number(e) && o(d, Number(e), e ? t.wellOn : t.wellOff, 0);
	}
	return {
		get pressed() {
			return c.pressed;
		},
		get revision() {
			return m;
		},
		save() {
			let e = [u([s, d]), c.save()];
			return () => {
				for (let t of e) t();
			};
		},
		layout(e) {
			m += 1, r = e;
		},
		setChecked(e, t = !0) {
			a = e, f || (t ? (h(Number(e)), g(e)) : (m += 1, i(s, Number(e)), i(d, Number(e))));
		},
		press(e, t) {
			f || (m += 1, f = {
				x: e,
				anchor: e,
				start: a,
				moved: !1,
				landing: a
			}, c.press(t));
		},
		drag(e) {
			if (!f || r.travel <= 0) return;
			let n = r.rtl ? -1 : 1, i = (e - f.x) * n;
			f.moved ||= Math.abs(i) > t.tapSlop, (e - f.anchor) * n * (f.landing ? -1 : 1) > t.dragCommit && (f.landing = !f.landing, f.anchor = e, g(f.landing));
			let a = Number(f.start) * r.travel + i, o = S(a, 0, r.travel);
			h((o + (p() ? 0 : w(a - o, t.pullLimit))) / r.travel);
		},
		release(e, t) {
			if (!f) return null;
			let n = e ? f.moved ? f.landing : !a : a;
			return m += 1, f = null, c.release(t), h(Number(n)), g(n), e ? n : null;
		},
		advance(e, t) {
			p() && (i(s, s.target), i(d, d.target)), l(s, e), l(d, e), Math.abs(d.value - d.target) < .001 && Math.abs(d.velocity) < .01 && i(d, d.target);
			let n = s.value * r.travel * (r.rtl ? -1 : 1), o = c.advance(e, t, n, r.thumbSize), u = {
				progress: o.progress,
				stretch: o.stretch,
				position: s.value,
				offset: n,
				well: d.value,
				on: f?.landing ?? a,
				moving: s.active || d.active || o.moving
			};
			return o.expansion !== void 0 && (u.expansion = o.expansion), o.crossScale !== void 0 && (u.crossScale = o.crossScale), o.lensOffset !== void 0 && (u.lensOffset = o.lensOffset), u;
		}
	};
}
// src/motion/slider.ts
function yr(e = {}) {
	let t = hr({
		...e,
		kind: "slider"
	}), n = E(), r = 1, a = !1, s = p.follow, c = !1, d = Infinity, f = !1, m = !1, h = null, g = 0;
	return {
		get pressed() {
			return t.pressed;
		},
		get revision() {
			return g;
		},
		save() {
			let e = [u([n]), t.save()], r = {
				initialized: c,
				upperLimit: d,
				returning: f,
				seeking: m,
				seekTarget: h
			};
			return () => {
				for (let t of e) t();
				({initialized: c, upperLimit: d, returning: f, seeking: m, seekTarget: h} = r);
			};
		},
		press(e, n = !1, i = !1, o, c = !1) {
			if (t.pressed) return;
			g += 1;
			let l = o !== void 0 && Number.isFinite(o) ? S(o, 0, 2) : +!i;
			a = l === 0, s = {
				...p.follow,
				response: Math.max(.001, p.follow.response * l)
			}, r = n ? -1 : 1, f = !1, m = c, h = null, t.press(e);
		},
		project(t, i, o) {
			let s = p.projection * t * r;
			return !c || a || e.reducedMotion?.() || i <= 0 || o <= 0 || Math.abs(s) < p.minimumProjection ? null : S(n.value / i + s / o, 0, 1);
		},
		release(e) {
			g += 1, f = !0, t.release(e);
		},
		advance(u, g, _, v = 0, y, b = Infinity) {
			let x = e.reducedMotion?.() ?? !1, C = !a && Number.isFinite(b) && b > 0 && y ? (b + y.width) / b : 1, T = _ + (t.pressed && !x ? v / C : 0);
			if (m && (h ??= T, T !== h && (m = !1)), !c || x || a || !t.pressed && !n.active && !f && !m) i(n, T);
			else if (T !== n.target) {
				let e = m ? p.seek : s;
				o(n, T, e);
			}
			c = !0, t.pressed || (f = !1, m = !1), l(n, u), Number.isFinite(b) ? d = b : v > 0 ? d = _ : _ > d && (d = Infinity);
			let E = S(n.value, 0, d), D = w((n.value - E) * C, p.pullLimit), O = t.advance(u, g, (E + D * (p.drift + p.stretch / 2)) * r, y), k = {
				progress: O.progress,
				stretch: O.stretch,
				position: E,
				pull: D,
				lensOffset: O.lensOffset ?? 0,
				moving: n.active || O.moving
			};
			return O.expansion !== void 0 && (k.expansion = O.expansion), O.crossScale !== void 0 && (k.crossScale = O.crossScale), k;
		}
	};
}
// src/react/engine.ts
var br = /* @__PURE__ */ ne({
	computedRadii: () => Vt,
	createGlassScene: () => Wn,
	createHighlightMachine: () => fr,
	createLensMachine: () => $,
	createPressMachine: () => rr,
	createSliderMachine: () => yr,
	createSwitchMachine: () => vr,
	highlightShapes: () => pr,
	lensRoom: () => ur,
	lensShapes: () => cr,
	press: () => te,
	pressShapes: () => ir,
	primeEngineModules: () => Un,
	resolveColor: () => ye,
	resolveRadii: () => j,
	sameShapes: () => Yn,
	slider: () => p,
	thumb: () => t,
	thumbShapes: () => _r
});
export { Y as C, re as S, Jn as _, gr as a, ft as b, pr as c, cr as d, sr as f, Yn as g, ir as h, hr as i, $ as l, tr as m, yr as n, _r as o, rr as p, vr as r, fr as s, br as t, ur as u, Wn as v, ve as w, lt as x, zt as y };
