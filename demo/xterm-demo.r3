Rebol [
	Title:   "Rebol/WebView - Rebol console in xterm.js"
	Needs:   3.22.5
	Purpose: {
		A terminal (xterm.js) in a WebView window, evaluating each entered
		line in Rebol. `show` displays an image in it, e.g. one drawn
		with the Blend2D or AGG extension. Shows the JS -> Rebol binding: the page calls
		`rebol(line)` and Rebol answers with `reply`.

		While a line is evaluated, `system/ports/output` and
		`system/ports/input` are a port writing into the terminal, so
		`print` output appears there and `ask`/`input` read from it.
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
		// Not handled by xterm (which would send ^V and ^C), so the browser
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

	const prompt = () => term.write('\r\n\x1b[32m>> \x1b[0m');
	const history = [];
	let line = '', pos = 0, busy = false, reading = false;

	// Replaces the edited text (from the cursor's start of it) - it may
	// follow a prompt of any length, ours or one written by `ask`.
	// Only the part after the unchanged start is redrawn, in one write,
	// so typing at the end of the line just writes the typed text.
	const edit = (text, at) => {
		let same = 0, s = '';
		while (same < pos && same < text.length && line[same] === text[same]) same++;
		if (pos > same) s += '\x1b[' + (pos - same) + 'D';
		s += text.slice(same) + '\x1b[K';
		const back = text.length - at;
		if (back > 0) s += '\x1b[' + back + 'D';
		term.write(s);
		line = text; pos = at;
	};

	// Called by Rebol: output of `print` and others, and `ask` prompts.
	window.out = s => term.write(s.replace(/\r?\n/g, '\r\n'));
	// Called by Rebol when `input` (or `ask`) waits for a line.
	window.startInput = () => { reading = true; line = ''; pos = 0; };
	const endInput = value => {
		reading = false; line = ''; pos = 0;
		input(value);                              // to Rebol's `read`
	};

	term.writeln('Rebol ' + 'console in xterm.js (Enter evaluates, Up/Down: history)');
	term.writeln('Try: show make image! [64x64 200.0.0]');
	term.write('\x1b[32m>> \x1b[0m');

	// Evaluates code entered at the prompt.
	const run = code => {
		busy = true;
		rebol(code)
			.then(res => { if (res) out(res); })
			.catch(err => term.write('\x1b[31m' + err + '\x1b[0m'))
			.finally(() => { busy = false; prompt(); });
	};

	term.onData(data => {
		if (busy && !reading) return;
		// Pasted text with line breaks (xterm makes them CR): at the prompt
		// it is evaluated as a whole, as if entered; `input` takes the
		// first line only.
		if (data.length > 1 && data.includes('\r')) {
			const lines = (line.slice(0, pos) + data + line.slice(pos)).split('\r');
			if (reading) {
				line = lines[0];
				term.write('\r\n');
				endInput(lines[0]);
				return;
			}
			while (lines.length > 1 && !lines[lines.length - 1].trim()) lines.pop();
			edit(lines[0], lines[0].length);
			for (const more of lines.slice(1)) term.write('\r\n\x1b[32m.. \x1b[0m' + more);
			term.write('\r\n');
			line = ''; pos = 0;
			run(lines.join('\n'));               // not kept in the one-line history
			return;
		}
		if (reading && data === '\r') {            // Enter: a line for `input`
			const text = line;
			term.write('\r\n');
			endInput(text);
		} else if (reading && data === '\x03') {   // Ctrl+C: `input` gets none
			term.write('^^C\r\n');
			endInput(null);
		} else if (data === '\r') {                // Enter
			const code = line;
			line = ''; pos = 0;
			term.write('\r\n');
			if (!code.trim()) { term.write('\x1b[32m>> \x1b[0m'); return; }
			history.push(code);
			history.at = history.length;
			run(code);
		} else if (data === '\x7f') {              // Backspace
			if (pos > 0) edit(line.slice(0, pos - 1) + line.slice(pos), pos - 1);
		} else if (data === '\x1b[D') {            // Left
			if (pos > 0) { pos--; term.write(data); }
		} else if (data === '\x1b[C') {            // Right
			if (pos < line.length) { pos++; term.write(data); }
		} else if (data === '\x1b[A' || data === '\x1b[B') {   // Up, Down
			if (reading || !history.length) return;
			history.at = Math.max(0, Math.min(history.length,
				(history.at ?? history.length) + (data === '\x1b[A' ? -1 : 1)));
			const text = history[history.at] || '';
			edit(text, text.length);
		} else if (data === '\x03') {              // Ctrl+C
			line = ''; pos = 0; term.write('^^C'); prompt();
		} else if (data >= ' ') {                  // printable (also one pasted line)
			edit(line.slice(0, pos) + data + line.slice(pos), pos + data.length);
		}
	});
	term.focus();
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

;; The terminal as a port: `write` shows text in it, `read` waits for
;; a line typed in it. It is `system/ports/output` and `system/ports/input`
;; while a line is evaluated.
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
			webview/eval w ajoin ["out(" to-json to string! data ");"]
			port
		]
		read: function [port][
			webview/eval w "startInput();"
			wake: either port? p: webview/event-port [reduce [p 0.05]][0.05]
			forever [
				;; Keeps the windows alive; a close is seen by `do-events`
				;; through `w/closed` once the evaluation is over.
				webview/poll-events
				if w/closed [return none]
				calls: w/calls
				while [not tail? calls][
					either calls/1 = "input" [
						line: first load-json calls/3   ;; none for Ctrl+C
						webview/reply w calls/2 "null"
						remove/part calls 3
						return line
					][	calls: skip calls 3 ]
				]
				wait wake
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

;; Evaluates one line and returns what the console would show.
evaluate: function [code [string!]][
	out-port: system/ports/output
	in-port:  system/ports/input
	system/ports/output: system/ports/input: terminal
	set/any 'result try [do code]       ;; `print` and others return unset
	system/ports/output: out-port
	system/ports/input:  in-port
	case [
		error? :result [form :result]
		unset? :result [""]
		'else [ajoin ["== " mold/part :result 10000]]
	]
]

w: webview/create
webview/set-title w "Rebol console"
webview/set-size  w 800x500 0
webview/bind      w "rebol"
webview/bind      w "input"
webview/bind      w "termSize"
cols: 80  rows: 24                      ;; updated by the page
webview/set-html  w page
terminal: open xterm://

webview/do-events w func [event][
	if event/type = 'custom [
		foreach [name id args] take/all w/calls [
			switch name [
				"rebol" [
					webview/reply w id to-json evaluate first load-json args
				]
				"termSize" [
					set [cols rows] load-json args
					webview/reply w id "null"
				]
			]
		]
	]
]
