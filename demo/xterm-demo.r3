Rebol [
	Title:   "Rebol/WebView - Rebol console in xterm.js"
	Needs:   3.22.5
	Purpose: {
		A terminal (xterm.js) in a WebView window, evaluating each entered
		line in Rebol. Shows the JS -> Rebol binding: the page calls
		`rebol(line)` and Rebol answers with `reply`.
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
	fit.fit();
	window.addEventListener('resize', () => fit.fit());

	const prompt = () => term.write('\r\n\x1b[32m>> \x1b[0m');
	const history = [];
	let line = '', pos = 0, busy = false;

	const redraw = () => {
		term.write('\r\x1b[2K\x1b[32m>> \x1b[0m' + line);
		const back = line.length - pos;
		if (back > 0) term.write('\x1b[' + back + 'D');
	};

	term.writeln('Rebol ' + 'console in xterm.js (Enter evaluates, Up/Down: history)');
	term.write('\x1b[32m>> \x1b[0m');

	term.onData(data => {
		if (busy) return;
		if (data === '\r') {                       // Enter
			const code = line;
			line = ''; pos = 0;
			term.write('\r\n');
			if (!code.trim()) { term.write('\x1b[32m>> \x1b[0m'); return; }
			history.push(code);
			history.at = history.length;
			busy = true;
			rebol(code)
				.then(out => { if (out) term.write(out.replace(/\n/g, '\r\n')); })
				.catch(err => term.write('\x1b[31m' + err + '\x1b[0m'))
				.finally(() => { busy = false; prompt(); });
		} else if (data === '\x7f') {              // Backspace
			if (pos > 0) { line = line.slice(0, pos - 1) + line.slice(pos); pos--; redraw(); }
		} else if (data === '\x1b[D') {            // Left
			if (pos > 0) { pos--; term.write(data); }
		} else if (data === '\x1b[C') {            // Right
			if (pos < line.length) { pos++; term.write(data); }
		} else if (data === '\x1b[A' || data === '\x1b[B') {   // Up, Down
			if (!history.length) return;
			history.at = Math.max(0, Math.min(history.length,
				(history.at ?? history.length) + (data === '\x1b[A' ? -1 : 1)));
			line = history[history.at] || ''; pos = line.length; redraw();
		} else if (data === '\x03') {              // Ctrl+C
			line = ''; pos = 0; term.write('^^C'); prompt();
		} else if (data >= ' ') {                  // printable (also pasted text)
			const text = data.replace(/[\r\n]+/g, ' ');
			line = line.slice(0, pos) + text + line.slice(pos);
			pos += text.length;
			redraw();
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

;; Evaluates one line and returns what the console would show.
evaluate: function [code [string!]][
	set/any 'result try [do code]       ;; `print` and others return unset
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
webview/set-html  w page

webview/do-events w func [event][
	if event/type = 'custom [
		foreach [name id args] take/all w/calls [
			webview/reply w id to-json evaluate first load-json args
		]
	]
]
