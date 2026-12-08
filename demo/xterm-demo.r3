Rebol [
	Title:   "Rebol/WebView - Rebol console in xterm.js"
	Needs:   3.22.5
	Purpose: {
		A terminal (xterm.js) in a WebView window, evaluating each entered
		line in Rebol. Shows the JS -> Rebol binding: the page calls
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
<style>
	html, body { margin: 0; height: 100%; background: #1e1e1e; }
	#term { height: 100%; padding: 4px; box-sizing: border-box; }
</style>
</head>
<body>
<div id="term"></div>
<script>
	const term = new Terminal({cursorBlink: true, fontSize: 14,
		theme: {background: '#1e1e1e'}});
	const fit = new FitAddon.FitAddon();
	term.loadAddon(fit);
	term.open(document.getElementById('term'));
	// Rebol keeps the size, for `query` on the terminal port (used by `help`).
	term.onResize(({cols, rows}) => termSize(cols, rows));
	fit.fit();
	termSize(term.cols, term.rows);
	window.addEventListener('resize', () => fit.fit());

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
	term.write('\x1b[32m>> \x1b[0m');

	term.onData(data => {
		if (busy && !reading) return;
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
			busy = true;
			rebol(code)
				.then(res => { if (res) out(res); })
				.catch(err => term.write('\x1b[31m' + err + '\x1b[0m'))
				.finally(() => { busy = false; prompt(); });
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
		} else if (data >= ' ') {                  // printable (also pasted text)
			const text = data.replace(/[\r\n]+/g, ' ');
			edit(line.slice(0, pos) + text + line.slice(pos), pos + text.length);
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
