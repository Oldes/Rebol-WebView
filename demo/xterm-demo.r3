Rebol [
	Title:   "Rebol/WebView - Rebol console in xterm.js"
	Needs:   3.22.21
	Purpose: {
		The Rebol REPL running in a terminal (xterm.js) in a WebView window.
		`system/ports/input` and `system/ports/output` are a port of the
		terminal: the REPL's line editor `take`s keys from it and writes
		to it, `print` output goes to it. `show` displays an image in it,
		e.g. one drawn with the Blend2D or AGG extension.
	}
	Note: {
		xterm.js is bundled in %xterm/ and inlined into the page, so the
		demo works offline and set-html needs no file paths.
	}
]

webview: import webview

page: {<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>$css</style>
<script>$xterm</script>
<script>$fit</script>
<script>$image</script>
<style>
	html { color-scheme: dark; }
	/* no page scrollbars: only the terminal scrolls, and while it is
	   refitted to a new font size it may be bigger than the window */
	html, body { margin: 0; height: 100%; background: #000000; overflow: hidden; }
	#term { height: 100%; padding: 4px; box-sizing: border-box; overflow: hidden; }

	/* dark scrollbar: `scrollbar-color` for Chromium (WebView2),
	   the pseudo-elements for WebKit (WebKitGTK, WKWebView) */
	.xterm-viewport { scrollbar-color: #4a4a4a #000000; }
	.xterm-viewport::-webkit-scrollbar { width: 10px; }
	.xterm-viewport::-webkit-scrollbar-track { background: #000000; }
	.xterm-viewport::-webkit-scrollbar-thumb { background: #4a4a4a; border-radius: 5px; }
	.xterm-viewport::-webkit-scrollbar-thumb:hover { background: #666; }

	/* settings menu in the top right corner, clear of the scrollbar */
	#menu { position: fixed; top: 6px; right: 18px; z-index: 10;
		font: 13px sans-serif; text-align: right; }
	#menu button { background: #2d2d2d; color: #ccc; border: 1px solid #444;
		border-radius: 4px; padding: 4px 10px; cursor: pointer; }
	#menu button:hover { background: #3a3a3a; color: #fff; }
	#menu-btn { opacity: 0.5; }
	#menu-btn:hover, #menu.open #menu-btn { opacity: 1; }
	#menu-items { display: none; margin-top: 4px; }
	#menu.open #menu-items { display: flex; flex-direction: column; gap: 2px; }
	#menu-items button { text-align: left; }
	#menu-items span { float: right; margin-left: 16px; color: #888; }
</style>
</head>
<body>
<div id="term"></div>
<div id="menu">
	<button id="menu-btn" title="Settings">&#9776;</button>
	<div id="menu-items">
		<button data-act="bigger">Larger font <span>Ctrl +</span></button>
		<button data-act="smaller">Smaller font <span>Ctrl &minus;</span></button>
		<button data-act="reset">Default font size <span>Ctrl 0</span></button>
	</div>
</div>
<script>
	// The font size is kept between runs, where the page may store it.
	const defaultFontSize = 14;
	let savedFontSize = 0;
	try { savedFontSize = +localStorage.getItem('fontSize') || 0; } catch (e) {}

	const term = new Terminal({cursorBlink: true,
		fontSize: savedFontSize || defaultFontSize,
		// the font Windows Terminal uses, then other good monospace fonts
		fontFamily: '"Cascadia Mono", "Cascadia Code", Consolas, '
			+ '"DejaVu Sans Mono", Menlo, "Liberation Mono", monospace',
		theme: {   // Tango Dark, as in Windows Terminal
			background: '#000000', foreground: '#D3D7CF',
			cursor: '#FFFFFF', selectionBackground: '#FFFFFF40',
			black:  '#000000', brightBlack:   '#555753',
			red:    '#CC0000', brightRed:     '#EF2929',
			green:  '#4E9A06', brightGreen:   '#8AE234',
			yellow: '#C4A000', brightYellow:  '#FCE94F',
			blue:   '#3465A4', brightBlue:    '#729FCF',
			magenta:'#75507B', brightMagenta: '#AD7FA8',
			cyan:   '#06989A', brightCyan:    '#34E2E2',
			white:  '#D3D7CF', brightWhite:   '#EEEEEC'
		}});
	const fit = new FitAddon.FitAddon();
	term.loadAddon(fit);
	// inline images (iTerm's protocol), used by `show`
	term.loadAddon(new ImageAddon.ImageAddon({sixelSupport: false}));
	term.open(document.getElementById('term'));
	// Rebol keeps the size, for `query` on the terminal port (used by `help`).
	term.onResize(({cols, rows}) => termSize(cols, rows));
	fit.fit();
	termSize(term.cols, term.rows);
	window.addEventListener('resize', () => fit.fit());

	const setFontSize = size => {
		size = Math.max(8, Math.min(32, size));
		term.options.fontSize = size;
		fit.fit();                                 // new cols/rows go to Rebol
		try { localStorage.setItem('fontSize', size); } catch (e) {}
	};
	const fontAction = act => setFontSize(
		act === 'bigger'  ? term.options.fontSize + 1 :
		act === 'smaller' ? term.options.fontSize - 1 : defaultFontSize);

	// Ctrl (Cmd on macOS) with +, - or 0 changes the font size.
	term.attachCustomKeyEventHandler(e => {
		if (e.type !== 'keydown' || !(e.ctrlKey || e.metaKey)) return true;
		// Not handled by xterm (which would send Ctrl+V and Ctrl+C), so the browser
		// pastes - the text comes to onData - or copies the selection.
		const key = e.key.toLowerCase();
		if (key === 'v') return false;
		if (key === 'c' && term.hasSelection()) return false;
		const act = {'+': 'bigger', '=': 'bigger', '-': 'smaller', '0': 'reset'}[e.key];
		if (!act) return true;
		e.preventDefault();                        // not the page zoom
		fontAction(act);
		return false;
	});

	const menu = document.getElementById('menu');
	document.getElementById('menu-btn').onclick = () => menu.classList.toggle('open');
	document.getElementById('menu-items').onclick = e => {
		const item = e.target.closest('button');
		if (item) fontAction(item.dataset.act);
	};
	// A click anywhere else closes the menu.
	document.addEventListener('mousedown', e => {
		if (!menu.contains(e.target)) menu.classList.remove('open');
	});
	// Back to typing after using the menu.
	menu.addEventListener('mouseup', () => setTimeout(() => term.focus()));

	// Called by Rebol: everything written to the terminal port.
	window.out = s => term.write(s.replace(/\r?\n/g, '\r\n'));

	// Keys go to Rebol, where the REPL's line editor takes them from the
	// terminal port: a char as its code (load-json rejects some control
	// chars in strings, like DEL), a special key as [name, modifiers]
	// with 1 shift, 2 alt, 4 control (that is xterm's code minus one).
	const special = {A: 'up', B: 'down', C: 'right', D: 'left', H: 'home', F: 'end'};
	const tilde = {'2': 'insert', '3': 'delete', '5': 'page-up', '6': 'page-down'};
	const toKeys = data => {
		let m;
		if (data === '\x1b[Z') return [['backtab', 1]];
		if ((m = /^^\x1b[\[O](?:1;(\d))?([ABCDHF])$/.exec(data)))
			return [[special[m[2]], m[1] ? m[1] - 1 : 0]];
		if ((m = /^^\x1b\[(\d)(?:;(\d))?~$/.exec(data)))
			return tilde[m[1]] ? [[tilde[m[1]], m[2] ? m[2] - 1 : 0]] : [];
		if (data.length > 1 && data[0] === '\x1b') return [];  // not used
		return Array.from(data, c => c.codePointAt(0));  // chars, also pasted text
	};
	// Rebol tells when it waits for keys. While it does not (it evaluates),
	// Ctrl+C interrupts the evaluation instead of being a key.
	let idle = false;
	window.rebolIdle = () => { idle = true; };
	term.onData(data => {
		if (data === '\x03' && !idle) { interrupt(); return; }
		const k = toKeys(data);
		if (k.length) { idle = false; keys(k); }
	});
	term.focus();
	// Typing goes to the terminal whenever the window is activated.
	window.addEventListener('focus', () => term.focus());
</script>
</body>
</html>}

;; The bundled xterm.js files are inlined into the page.
dir: any [system/script/path what-dir]   ;; next to this script
page: reword page reduce [
	'css   read/string dir/xterm/xterm.css
	'xterm read/string dir/xterm/xterm.js
	'fit   read/string dir/xterm/addon-fit.js
	'image read/string dir/xterm/addon-image.js
]

;; Keys from the page, waiting to be taken by the REPL.
key-queue: copy []
cols: rows: 0                          ;; the terminal size, from the page
told-idle?: false                      ;; the page knows that Rebol waits for keys
echo?: true                            ;; off while `input/hide` reads

;; Removes the first key from the queue and returns it as a char or a key
;; word, setting system/state/control?, shift? and alt? from its modifiers.
next-key: function [][
	key: first key-queue
	remove key-queue
	mods: 0
	if block? key   [mods: key/2  key: to word! key/1]
	if integer? key [key: to char! key]
	system/state/shift?:   0 < (mods and 1)
	system/state/alt?:     0 < (mods and 2)
	system/state/control?: 0 < (mods and 4)
	key
]

;; Handles calls from the page (and keeps the window alive).
pump: does [
	webview/poll-events
	foreach [name id args] take/all w/calls [
		switch name [
			"keys"     [append key-queue first load-json args  told-idle?: false]
			"termSize" [set [cols rows] load-json args]
		]
		webview/reply w id "null"
	]
]
wake: either port? p: webview/event-port [reduce [p 0.05]][0.05]

;; The terminal as a port. Inside the actor, `take`, `read`, `write`
;; and `query` are the actor's own functions.
sys/make-scheme [
	title: "Terminal in the demo window"
	name:  'xterm
	actor: [
		open:  func [port][port]
		query: func [port field /local info][
			info: reduce ['window-cols cols 'window-rows rows]
			case [
				word?  field [select info field]
				block? field [collect [foreach f field [keep select info f]]]
				'else        [info]
			]
		]
		write: func [port data][
			unless w/closed [
				webview/eval w ajoin ["out(" to-json to string! data ");"]
			]
			port
		]
		;; One key, for `read-key`: a char or a key word, with
		;; system/state/control?, shift? and alt? set. With /all (used by
		;; the REPL) a block of keys: plain chars up to the first other key,
		;; so e.g. pasted text is written to the terminal at once.
		;; (`all` is the refinement here, so `lib/all` would be the function.)
		take: function [port /all][
			if lib/all [empty? key-queue  not told-idle?][
				webview/eval w "rebolIdle();"  ;; Ctrl+C is a key now
				set 'told-idle? true           ;; (a set-word would be local here)
			]
			while [empty? key-queue][
				pump
				if w/closed [return #"^C"]    ;; ends the REPL
				if empty? key-queue [wait wake]
			]
			unless all [return next-key]
			keys: copy []
			until [
				append keys key: next-key
				any [empty? key-queue  not char? key  key < #" "  system/state/alt?]
			]
			keys
		]
		;; `input/hide` turns the echo off: the input is then shown as `*`.
		modify: func [port field value][
			if field = 'echo [echo?: value]
			value
		]
		;; One line, for `input` and `ask`, edited with Backspace only.
		read: function [port][
			line: copy ""
			forever [
				key: take port
				case [
					find [#"^M" #"^/"] key [write port "^/"  return line]
					any [none? key  key = #"^C"] [write port "^/"  return none]
					find [backspace #"^H" #"^(7F)"] key [
						unless empty? line [
							remove back tail line
							write port "^H ^H"
						]
					]
					all [char? key  key >= #" "] [
						append line key
						write port either echo? [key][#"*"]
					]
				]
			]
		]
	]
]

;; Shows an image in the terminal, using iTerm's inline image protocol:
;; ESC ] 1337 ; File=inline=1;size=<bytes> : <base64> BEL
;; It is plain output, so it works in any terminal which supports
;; the protocol too (iTerm2, WezTerm...), not only in this window.
show: function [
	"Shows an image in the terminal"
	image [image! file! url! binary!] "Image, or a PNG, JPEG or GIF file or data"
][
	data: case [
		image?  image [encode 'png image]
		binary? image [image]
		'else         [read image]
	]
	prin ajoin [
		"^[]1337;File=inline=1;size=" length? data ":"
		enbase/flat data 64 "^G"   ;; no line breaks in the data
	]
]

w: webview/create
webview/set-title w "Rebol console"
webview/set-size  w 800x500 0
webview/bind      w "keys"
webview/bind      w "termSize"
webview/bind/escape w "interrupt"     ;; Ctrl+C while Rebol evaluates
webview/set-html  w page
terminal: open xterm://

;; Wait for the page: it reports the terminal size once it is ready.
while [zero? cols][
	pump
	if w/closed [quit]
	wait wake
]

webview/focus w                        ;; typing goes to the terminal at once
console-port: system/ports/input
system/ports/output: system/ports/input: terminal
print "Rebol console in xterm.js. Try: show make image! [64x64 200.0.0]"
rebol-console                          ;; the REPL, until quit or the window closes
system/ports/output: system/ports/input: console-port
unless w/closed [webview/close w]
quit
