## The Voxel Forest launcher. Players install the kit once (VoxelForest.exe = stock Godot 4.7.2 for
## Windows, plus VoxelForest.pck = this launcher). Every start it:
##   1. updates itself: channels/launcher.json names the newest launcher pack; the kit's launcher
##      downloads it and hands over to it ("--inner"), so the kit never needs reinstalling;
##   2. reads channels/<stable|dev>.json, downloads the newest game pack for that channel
##      (checked by SHA-256) and shows its date and notes;
##   3. PLAY starts the game pack for that channel (a "server" in the manifest is passed on for co-op later).
## This repo is public: no server code, no secrets, ever.
extends Control

const LAUNCHER_VERSION := 5
const RECHECK_SECONDS := 90.0   # while open, look for a new launcher or game build this often
const RAW := "https://raw.githubusercontent.com/TheNasky/VoxelForest-Launcher/main/channels/"
## The DEV channel is private: its manifest and packs come from the developer's own update server and need the
## access code the developer gave you (sent in a header, kept only in this PC's launcher config).
const DEV_BASE := "https://forest.valentin-ballesteros.site/"
const GAME_DIR := "user://game/"
const LAUNCHER_DIR := "user://launcher/"
const CONFIG := "user://launcher.json"
const GREEN := Color(0.55, 0.95, 0.5)
const DIM := Color(0.74, 0.88, 0.78)
const WARN := Color(1.0, 0.72, 0.3)
const BG := Color(0.035, 0.07, 0.055)
const SKY_TOP := Color(0.05, 0.11, 0.13)
const SKY_LOW := Color(0.2, 0.42, 0.36)
const SUN := Color(0.96, 0.93, 0.7)
const HILL := [Color(0.13, 0.3, 0.24), Color(0.09, 0.23, 0.17), Color(0.05, 0.14, 0.1)]

var cfg := {"channel": "stable", "code": ""}
var manifest := {}
var local := {}            # user://game/<channel>/version.json: the pack we have
var raw := RAW             # --channels=<base url> for tests (used for every channel when given)
var dev_base := DEV_BASE
var code_edit: LineEdit
var http: HTTPRequest
var dl: HTTPRequest
var _dl_kind := ""         # "game" or "launcher"
var _pending_launcher := {}
var _quiet := false          # a background re-check stays silent unless it finds something

var status_lbl: Label
var ver_lbl: Label
var notes_box: RichTextLabel
var bar: ProgressBar
var play_btn: Button
var check_btn: Button
var ch_btns := {}

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	DirAccess.make_dir_recursive_absolute(GAME_DIR)
	DirAccess.make_dir_recursive_absolute(LAUNCHER_DIR)
	var c = _read_json(CONFIG)
	if c is Dictionary:
		cfg.merge(c, true)
	var uargs := OS.get_cmdline_user_args()
	for a in uargs:
		if a.begins_with("--channels="):
			raw = a.substr(11).trim_suffix("/") + "/"
			dev_base = raw
		elif a.begins_with("--channel="):
			cfg.channel = a.substr(10)
	# the kit's launcher hands over to a newer launcher we already downloaded
	var mine = _read_json(LAUNCHER_DIR + "version.json")
	if not "--inner" in uargs and _from_pack() and mine is Dictionary \
			and int(mine.get("launcher", 0)) > LAUNCHER_VERSION and FileAccess.file_exists(LAUNCHER_DIR + str(mine.pck)):
		_relaunch(LAUNCHER_DIR + str(mine.pck))
		return
	http = HTTPRequest.new()
	http.timeout = 15.0
	add_child(http)
	dl = HTTPRequest.new()
	dl.download_chunk_size = 256 * 1024
	add_child(dl)
	dl.request_completed.connect(_on_download)
	_build_ui()
	_select_channel(str(cfg.channel), false)
	_check_launcher()
	var tmr := Timer.new()
	tmr.wait_time = RECHECK_SECONDS
	tmr.autostart = true
	tmr.timeout.connect(_recheck)
	add_child(tmr)

func _from_pack() -> bool:
	return not FileAccess.file_exists("res://project.godot")

func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func _write_json(path: String, d: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(d))
	f.close()

## The access code goes only to the private dev server.
func _headers_for(url: String) -> PackedStringArray:
	if str(cfg.channel) == "dev" and url.begins_with(dev_base) and str(cfg.code) != "":
		return PackedStringArray(["X-Access-Code: " + str(cfg.code)])
	return PackedStringArray()

func _base_for(channel: String) -> String:
	return dev_base if channel == "dev" else raw

func _fetch(url: String, cb: Callable) -> void:
	http.cancel_request()
	for c in http.request_completed.get_connections():
		http.request_completed.disconnect(c.callable)
	http.request_completed.connect(cb, CONNECT_ONE_SHOT)
	if http.request(url + "?t=%d" % Time.get_unix_time_from_system(), _headers_for(url)) != OK:
		cb.call(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())

static func _parse(result: int, code: int, body: PackedByteArray) -> Variant:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return null
	return JSON.parse_string(body.get_string_from_utf8())

# ------------------------------------------------------------------ 1. launcher self-update
func _check_launcher() -> void:
	_status("Checking for launcher updates...")
	_fetch(raw + "launcher.json", func(r, c, _h, b):
		var m = _parse(r, c, b)
		if m is Dictionary and int(m.get("launcher", 0)) > LAUNCHER_VERSION and str(m.get("pck_url", "")) != "" and _from_pack():
			_pending_launcher = m
			_download("launcher", str(m.pck_url), LAUNCHER_DIR + "launcher-%d.part" % int(m.launcher))
		else:
			_check_game())

func _relaunch(pck: String) -> void:
	var args := ["--main-pack", ProjectSettings.globalize_path(pck), "--", "--inner"]
	for a in OS.get_cmdline_user_args():
		if a != "--inner":
			args.append(a)
	OS.create_process(OS.get_executable_path(), args)
	get_tree().quit.call_deferred()

# ------------------------------------------------------------------ 2. game pack for the channel
func _channel_dir() -> String:
	return GAME_DIR + str(cfg.channel) + "/"

func _local_pck() -> String:
	return _channel_dir() + str(local.get("pck", "game.pck"))

func _check_game() -> void:
	manifest = {}
	if str(cfg.channel) == "dev" and str(cfg.code) == "":
		_offline("DEV is private. Type the access code you were given in the box above, then press CHECK FOR UPDATE.")
		return
	_status("Checking for %s updates..." % str(cfg.channel))
	_fetch(_base_for(str(cfg.channel)) + str(cfg.channel) + ".json", _on_manifest)

func _on_manifest(r: int, c: int, _h: PackedStringArray, b: PackedByteArray) -> void:
	var m = _parse(r, c, b)
	if not (m is Dictionary) or not m.has("version"):
		if c == 401:
			_offline("The access code was not accepted. Check it and press CHECK FOR UPDATE, or ask for a new one.")
		elif c == 429:
			_offline("Too many wrong codes from this address. Wait ten minutes and try again.")
		elif str(cfg.channel) == "dev" and c == 0:
			_offline("The dev update server did not answer. The developer's PC may be off.")
		else:
			_offline("Could not reach the update server%s." % ((" (%d)" % c) if c > 0 else ""))
		return
	if str(m.get("pack_url", "")) == "":
		_show_notes(m)
		_offline("No %s build has been published yet. Nothing to download until the developer publishes one; this launcher will fetch it by itself once there is one." % str(cfg.channel))
		return
	manifest = m
	if not str(m.pack_url).begins_with("http"):
		manifest.pack_url = _base_for(str(cfg.channel)) + str(m.pack_url)
	_show_notes(m)
	if str(local.get("version", "")) == str(m.version) and FileAccess.file_exists(_local_pck()):
		_ready_to_play("Up to date. Latest %s build: %s" % [str(cfg.channel), when(m)])
		return
	_status("Downloading %s build %s..." % [str(cfg.channel), m.version])
	_download("game", str(manifest.pack_url), _channel_dir() + str(m.version) + ".part")

## Runs on a timer while the launcher is open: an update that appears now is picked up without a restart
## (a new launcher downloads and relaunches itself; a new game build downloads and replaces the old one).
func _recheck() -> void:
	if _dl_kind != "" and dl.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return    # a download is running
	_quiet = true
	_check_launcher()

func _download(kind: String, url: String, to: String) -> void:
	_quiet = false
	DirAccess.make_dir_recursive_absolute(to.get_base_dir())
	_dl_kind = kind
	bar.visible = true
	bar.value = 0
	dl.cancel_request()
	dl.download_file = to
	if dl.request(url, _headers_for(url)) != OK:
		_on_download(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())

func _on_download(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
	bar.visible = false
	var part := dl.download_file
	var m: Dictionary = _pending_launcher if _dl_kind == "launcher" else manifest
	var ok := result == HTTPRequest.RESULT_SUCCESS and code == 200
	if ok and str(m.get("sha256", "")) != "" and FileAccess.get_sha256(part) != str(m.sha256):
		ok = false
	if not ok:
		DirAccess.remove_absolute(part)
		if _dl_kind == "launcher":
			_check_game()   # a failed launcher update never blocks playing
		else:
			_offline("The download failed or was damaged (%s). Press CHECK FOR UPDATE to retry." % str(code))
		return
	var final := part.get_basename() + ".pck"
	DirAccess.remove_absolute(final)
	DirAccess.rename_absolute(part, final)
	if _dl_kind == "launcher":
		_write_json(LAUNCHER_DIR + "version.json", {"launcher": int(m.launcher), "pck": final.get_file()})
		_relaunch(final)
		return
	local = {"version": m.version, "pck": final.get_file(), "server": m.get("server", ""), "args": m.get("args", []),
		"published_unix": int(m.get("published_unix", 0))}
	_write_json(_channel_dir() + "version.json", local)
	_cleanup_old_packs()
	_ready_to_play("Updated. Latest %s build: %s" % [str(cfg.channel), when(m)])

func _cleanup_old_packs() -> void:
	var keep := str(local.get("pck", ""))
	for f in DirAccess.get_files_at(_channel_dir()):
		if (f.ends_with(".pck") or f.ends_with(".part")) and f != keep:
			DirAccess.remove_absolute(_channel_dir() + f)   # a running game keeps its file locked: fine

func _offline(why: String) -> void:
	if FileAccess.file_exists(_local_pck()):
		_ready_to_play(why + " You can play the build you have (%s)." % str(local.get("version", "")))
	else:
		_status(why)
		_refresh()
	_quiet = false

func _ready_to_play(msg: String) -> void:
	_status(msg)
	_refresh()
	_quiet = false
	if "--auto-play" in OS.get_cmdline_user_args():   # tests: play as soon as the pack is ready
		_play()

# ------------------------------------------------------------------ 3. play
func _server() -> String:
	return str(manifest.get("server", local.get("server", "")))

func _play() -> void:
	var args := ["--main-pack", ProjectSettings.globalize_path(_local_pck()), "--", "--channel=" + str(cfg.channel)]
	for a in manifest.get("args", local.get("args", [])):   # e.g. --map=pit: how this build should start
		args.append(str(a))
	if _server() != "":
		args.append("--server-url=" + _server())
	OS.create_process(OS.get_executable_path(), args)
	get_tree().quit()

## "Tue 17 Nov 2026, 03:10 (2 h ago)" in this PC's time zone.
static func when(m: Dictionary) -> String:
	var t := int(m.get("published_unix", 0))
	if t <= 0:
		return str(m.get("date", "unknown date"))
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var d := Time.get_datetime_dict_from_unix_time(t + bias)
	var days := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
	var months := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var s := "%s %d %s %d, %02d:%02d" % [days[d.weekday], d.day, months[d.month - 1], d.year, d.hour, d.minute]
	var ago := int(Time.get_unix_time_from_system()) - t
	if ago >= 0:
		s += " (%s ago)" % ("%d min" % maxi(1, ago / 60) if ago < 3600 else ("%d h" % (ago / 3600) if ago < 86400 else "%d d" % (ago / 86400)))
	return s

# ------------------------------------------------------------------ UI
func _select_channel(ch: String, recheck := true) -> void:
	if ch != "dev":
		ch = "stable"
	cfg.channel = ch
	_write_json(CONFIG, cfg)
	var lv = _read_json(_channel_dir() + "version.json")
	local = lv if lv is Dictionary else {}
	for k in ch_btns:
		ch_btns[k].button_pressed = k == ch
	code_edit.visible = ch == "dev"
	_refresh()
	if recheck:
		_check_game()

func _refresh() -> void:
	play_btn.disabled = not FileAccess.file_exists(_local_pck())
	ver_lbl.text = "%s BUILD  %s   ·   launcher %d%s" % [str(cfg.channel).to_upper(), str(local.get("version", "none yet")), LAUNCHER_VERSION,
		("  ·  server %s" % _server()) if _server() != "" else ""]

func _status(t: String, warn := false) -> void:
	if _quiet:
		return
	status_lbl.text = t
	status_lbl.add_theme_color_override("font_color", WARN if warn else GREEN)
	print("[launcher] ", t)

func _show_notes(m: Dictionary) -> void:
	var txt := "[color=#5dff8a]%s BUILD  ·  %s[/color]\n[color=#8fa897]%s[/color]\n\n" % [
		str(cfg.channel).to_upper(), when(m).to_upper(), str(m.get("version", ""))]
	for l in m.get("notes", []):
		txt += "•  %s\n" % str(l)
	notes_box.text = txt

func _process(_dt: float) -> void:
	if dl and dl.get_http_client_status() == HTTPClient.STATUS_BODY and dl.get_body_size() > 0:
		bar.value = 100.0 * dl.get_downloaded_bytes() / dl.get_body_size()

## Blocky forest backdrop: sky bands, a square sun, stepped hills and voxel trees, all rectangles.
func _draw() -> void:
	var sz := size
	if sz.x < 10:
		return
	var bands := 18
	for i in bands:
		var t := float(i) / (bands - 1)
		draw_rect(Rect2(0, sz.y * i / bands, sz.x, sz.y / bands + 1), SKY_TOP.lerp(SKY_LOW, t))
	var u := 16.0
	draw_rect(Rect2(sz.x - 250, 70, u * 5, u * 5), SUN)
	draw_rect(Rect2(sz.x - 250 + u, 70 + u, u * 3, u * 3), SUN.lightened(0.35))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for layer in 3:
		var base := sz.y * (0.66 + layer * 0.1)
		var col: Color = HILL[layer]
		var x := 0.0
		var h := base
		while x < sz.x:
			h = clampf(h + rng.randi_range(-1, 1) * u, base - u * 5, base + u * 3)
			draw_rect(Rect2(x, h, u * 2, sz.y - h), col)
			if layer > 0 and rng.randf() < 0.16:
				_tree(Vector2(x, h), u, rng.randi_range(3, 6), col.lightened(0.07), layer)
			x += u * 2

func _tree(root: Vector2, u: float, height: int, leaf: Color, layer: int) -> void:
	var trunk := Color(0.2, 0.15, 0.11).lerp(BG, 0.35 * (2 - layer))
	draw_rect(Rect2(root.x + u * 0.5, root.y - u * height, u, u * height), trunk)
	for i in 3:
		var w := u * (4 - i) * 1.0
		draw_rect(Rect2(root.x + u - w * 0.5, root.y - u * (height + 1 + i * 2), w, u * 2), leaf.lightened(0.03 * i))

func _build_ui() -> void:
	var col := VBoxContainer.new()
	col.position = Vector2(72, 44)
	col.custom_minimum_size = Vector2(700, 0)
	col.add_theme_constant_override("separation", 12)
	add_child(col)
	var title := _label("VOXEL FOREST", 80, GREEN)
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	title.add_theme_constant_override("shadow_offset_x", 6)
	title.add_theme_constant_override("shadow_offset_y", 6)
	col.add_child(title)
	col.add_child(_label("PLAYTEST LAUNCHER", 16, DIM))
	var chrow := HBoxContainer.new()
	chrow.add_theme_constant_override("separation", 10)
	col.add_child(chrow)
	for ch in ["stable", "dev"]:
		var b := _button(chrow, ch.to_upper(), func(): _select_channel(ch), false)
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(160, 42)
		ch_btns[ch] = b
	code_edit = LineEdit.new()
	code_edit.placeholder_text = "access code (VF-...)"
	code_edit.secret = true
	code_edit.custom_minimum_size = Vector2(420, 40)
	code_edit.text = str(cfg.code)
	code_edit.text_changed.connect(func(t: String) -> void:
		cfg.code = t.strip_edges()
		_write_json(CONFIG, cfg))
	code_edit.text_submitted.connect(func(_t: String) -> void: _check_game())
	col.add_child(code_edit)
	notes_box = RichTextLabel.new()
	notes_box.bbcode_enabled = true
	notes_box.custom_minimum_size = Vector2(700, 230)
	notes_box.add_theme_color_override("default_color", Color(0.9, 0.96, 0.9))
	notes_box.add_theme_font_size_override("normal_font_size", 17)
	notes_box.add_theme_stylebox_override("normal", _panel(Color(0.04, 0.09, 0.07, 0.86)))
	notes_box.text = "Loading..."
	col.add_child(notes_box)
	bar = ProgressBar.new()
	bar.visible = false
	bar.custom_minimum_size = Vector2(700, 18)
	bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = GREEN
	bar.add_theme_stylebox_override("fill", fill)
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.04, 0.09, 0.07)
	bar.add_theme_stylebox_override("background", track)
	col.add_child(bar)
	status_lbl = _label("", 17, GREEN)
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.custom_minimum_size = Vector2(700, 0)
	status_lbl.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	col.add_child(status_lbl)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	col.add_child(row)
	play_btn = _button(row, "PLAY", _play, true)
	check_btn = _button(row, "CHECK FOR UPDATE", _check_game, false)
	_button(row, "QUIT", func(): get_tree().quit(), false)
	ver_lbl = _label("", 17, Color(0.85, 0.95, 0.88, 0.95))
	ver_lbl.position = Vector2(72, 684)
	add_child(ver_lbl)

## Dark glass panel with a chunky square border and a bright left edge.
func _panel(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = Color(GREEN, 0.4)
	sb.set_border_width_all(2)
	sb.border_width_left = 6
	sb.set_content_margin_all(16)
	return sb

func _label(t: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

## Square block buttons with a light top and a dark bottom edge, like a voxel face.
func _button(p: Control, text: String, cb: Callable, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(240 if primary else 200, 60 if primary else 48)
	b.add_theme_font_size_override("font_size", 28 if primary else 16)
	var base := Color(0.2, 0.55, 0.25) if primary else Color(0.1, 0.2, 0.15)
	for st in ["normal", "hover", "pressed", "disabled"]:
		var s := StyleBoxFlat.new()
		var c: Color = {"normal": base, "hover": base.lightened(0.14), "pressed": base.darkened(0.12), "disabled": Color(0.09, 0.13, 0.11)}[st]
		s.bg_color = c
		s.border_color = c.lightened(0.28) if st != "disabled" else Color(0.15, 0.2, 0.17)
		s.set_border_width_all(2)
		s.border_width_bottom = 6 if st != "pressed" else 2
		s.border_color = c.lightened(0.3)
		s.set_corner_radius_all(0)
		s.content_margin_top = 4 if st != "pressed" else 8
		b.add_theme_stylebox_override(st, s)
	b.add_theme_color_override("font_color", Color(0.94, 1.0, 0.94))
	b.add_theme_color_override("font_pressed_color", GREEN)
	b.add_theme_color_override("font_disabled_color", Color(0.4, 0.5, 0.44))
	b.pressed.connect(cb)
	p.add_child(b)
	return b
