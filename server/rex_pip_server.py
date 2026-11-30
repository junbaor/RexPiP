#!/usr/bin/env python3
"""
[INPUT]: depends on local `rex` CLI, `ffmpeg`, compiled `RexFrameRenderer` binary, `rex_html_parser.py`, and `web_index.html`
[OUTPUT]: HTTP server on 0.0.0.0:8787 serving low-latency 0.6s HLS stream (`/hls/stream.m3u8`), instant preview snapshot (`/api/preview.png`), and rich display config API (`/api/state`, `/api/target`)
[POS]: Mac-side control plane and streaming orchestrator for RexPiP
[PROTOCOL]: Update this header on change, then check AGENTS.md
"""

import argparse
import html
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from rex_html_parser import (
    ASPECT_DIMENSIONS,
    CORNER_SIDE_RATIO,
    FONT_CHAR_RATIO,
    VALID_ALIGNMENTS,
    VALID_CORNER_INSETS,
    VALID_FONT_FAMILIES,
    VALID_LINE_SPACINGS,
    VALID_THEMES,
    parse_rex_html_to_lines,
)
from rex_http import ThreadingHTTPServer, make_handler

SERVER_DIR = Path(__file__).resolve().parent
RENDERER_SRC = SERVER_DIR / "RexFrameRenderer.swift"
RENDERER_BIN = SERVER_DIR / ".build" / "rex-frame-renderer"
WEB_INDEX_HTML = SERVER_DIR / "web_index.html"

FPS = 10


def get_tailscale_ip() -> Optional[str]:
    try:
        out = subprocess.check_output(["tailscale", "ip", "-4"], stderr=subprocess.DEVNULL, timeout=2)
        for line in out.decode("utf-8", errors="ignore").splitlines():
            ip = line.strip()
            if ip:
                return ip
    except Exception:
        pass
    return None


def ensure_renderer_binary() -> Path:
    RENDERER_BIN.parent.mkdir(parents=True, exist_ok=True)
    need_build = not RENDERER_BIN.exists()
    if not need_build:
        if RENDERER_SRC.stat().st_mtime > RENDERER_BIN.stat().st_mtime:
            need_build = True
    if need_build:
        print(f"[RexPiP] Compiling {RENDERER_SRC.name} -> {RENDERER_BIN} ...", flush=True)
        subprocess.run(
            [
                "swiftc",
                "-O",
                str(RENDERER_SRC),
                "-o",
                str(RENDERER_BIN),
                "-framework",
                "AppKit",
                "-framework",
                "CoreGraphics",
                "-framework",
                "CoreText",
            ],
            check=True,
        )
        print("[RexPiP] Renderer compiled OK.", flush=True)
    return RENDERER_BIN


def run_rex(args: List[str], timeout: float = 3.0) -> Tuple[int, str]:
    try:
        proc = subprocess.run(
            ["rex"] + args,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            text=True,
        )
        return proc.returncode, proc.stdout
    except Exception as exc:
        return 1, str(exc)


class RexPiPState:
    def __init__(self, hls_dir: Path, preview_png: Path):
        self.lock = threading.Lock()
        self.hls_dir = hls_dir
        self.preview_png = preview_png

        # Target & Display configuration
        self.mode = "auto"
        self.pinned_block_id: Optional[str] = None
        self.aspect_ratio: str = "16:9"
        self.auto_fit_width: bool = False
        self.font_size: int = 18
        self.effective_font_size: int = 18
        self.font_family: str = "sf_mono"
        self.line_spacing: str = "normal"
        self.corner_inset: str = "normal"
        self.alignment: str = "left"
        self.show_header: bool = True
        self.show_clock: bool = True
        self.status_edge_glow: bool = False
        self.theme: str = "midnight"

        self.render_seq: int = 0
        self.stream_generation: int = 1
        self.sessions: List[Dict[str, Any]] = []
        self.active_target: Optional[Dict[str, Any]] = None
        self.last_error: Optional[str] = None
        self.last_capture_ts: float = 0.0
        self.tailscale_ip = get_tailscale_ip()

        self._pipeline_lock = threading.Lock()
        self._renderer_proc: Optional[subprocess.Popen] = None
        self._ffmpeg_proc: Optional[subprocess.Popen] = None
        self._stop_event = threading.Event()
        self._wake_event = threading.Event()
        self._last_pushed_sig: str = ""
        self._cached_html: str = ""
        self._cached_block_id: Optional[str] = None
        self._auto_candidate: Optional[Dict[str, Any]] = None
        self._metadata_cache: Dict[str, Tuple[float, str, str, int]] = {}

    def current_dimensions(self) -> Tuple[int, int]:
        return ASPECT_DIMENSIONS.get(self.aspect_ratio, (1280, 720))

    def _spawn_encoder_pipeline(self) -> None:
        with self._pipeline_lock:
            self._terminate_encoder_procs()
            self.hls_dir.mkdir(parents=True, exist_ok=True)
            for p in self.hls_dir.glob("*"):
                try:
                    p.unlink()
                except OSError:
                    pass

            w, h = self.current_dimensions()
            renderer_bin = ensure_renderer_binary()
            self._renderer_proc = subprocess.Popen(
                [
                    str(renderer_bin),
                    "--width",
                    str(w),
                    "--height",
                    str(h),
                    "--fps",
                    str(FPS),
                ],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=sys.stderr,
            )

            # 0.6s independent HLS segments (GOP = 6 frames @ 10fps -> RFC 8216 TARGETDURATION:1)
            gop = 6
            ffmpeg_cmd = [
                "ffmpeg",
                "-hide_banner",
                "-loglevel",
                "error",
                "-f",
                "rawvideo",
                "-pix_fmt",
                "bgra",
                "-s",
                f"{w}x{h}",
                "-r",
                str(FPS),
                "-i",
                "pipe:0",
                "-re",
                "-f",
                "lavfi",
                "-i",
                "anullsrc=channel_layout=mono:sample_rate=44100",
                "-map",
                "0:v:0",
                "-map",
                "1:a:0",
                "-c:v",
                "libx264",
                "-preset",
                "ultrafast",
                "-tune",
                "zerolatency",
                "-profile:v",
                "main",
                "-level",
                "3.1",
                "-pix_fmt",
                "yuv420p",
                "-b:v",
                "1500k",
                "-maxrate",
                "2200k",
                "-bufsize",
                "2500k",
                "-g",
                str(gop),
                "-keyint_min",
                str(gop),
                "-sc_threshold",
                "0",
                "-c:a",
                "aac",
                "-b:a",
                "16k",
                "-ac",
                "1",
                "-ar",
                "44100",
                "-f",
                "hls",
                "-hls_time",
                "0.6",
                "-hls_list_size",
                "4",
                "-hls_flags",
                "delete_segments+independent_segments+temp_file",
                "-hls_segment_filename",
                str(self.hls_dir / "seg_%05d.ts"),
                str(self.hls_dir / "stream.m3u8"),
            ]
            self._ffmpeg_proc = subprocess.Popen(
                ffmpeg_cmd,
                stdin=self._renderer_proc.stdout,
                stdout=subprocess.DEVNULL,
                stderr=sys.stderr,
            )
            assert self._renderer_proc.stdout is not None
            self._renderer_proc.stdout.close()

    def _terminate_encoder_procs(self) -> None:
        for proc in (self._renderer_proc, self._ffmpeg_proc):
            if proc and proc.poll() is None:
                try:
                    proc.terminate()
                    proc.wait(timeout=1.5)
                except Exception:
                    try:
                        proc.kill()
                    except Exception:
                        pass
        self._renderer_proc = None
        self._ffmpeg_proc = None

    def start_pipeline(self) -> None:
        self._spawn_encoder_pipeline()
        t = threading.Thread(target=self._poll_loop, daemon=True)
        t.start()

    def stop_pipeline(self) -> None:
        self._stop_event.set()
        self._wake_event.set()
        with self._pipeline_lock:
            self._terminate_encoder_procs()

    def _fetch_block_meta(self, block_id: str) -> Tuple[str, str, int]:
        now = time.time()
        cached = self._metadata_cache.get(block_id)
        if cached and (now - cached[0]) < 1.5:
            return cached[1], cached[2], cached[3]

        title = ""
        status = "live"
        cols = 80
        rc, out = run_rex(["block", "call", "-b", block_id, "title", "{}"], timeout=1.5)
        if rc == 0:
            try:
                title = json.loads(out).get("title") or ""
            except Exception:
                pass
        rc2, out2 = run_rex(["block", "call", "-b", block_id, "program_status", "{}"], timeout=1.5)
        if rc2 == 0:
            try:
                records = json.loads(out2).get("records") or []
                if records:
                    status = records[-1].get("state") or "live"
            except Exception:
                pass
        rc3, out3 = run_rex(["block", "call", "-b", block_id, "size", "{}"], timeout=1.5)
        if rc3 == 0:
            try:
                c = int(json.loads(out3).get("columns") or 80)
                if c > 0:
                    cols = c
            except Exception:
                pass

        self._metadata_cache[block_id] = (now, title, status, cols)
        return title, status, cols

    def _discover_sessions(self) -> Tuple[List[Dict[str, Any]], Optional[Dict[str, Any]]]:
        rc, out = run_rex(["ls", "--json"], timeout=2.0)
        if rc != 0:
            raise RuntimeError(f"rex ls failed: {out.strip()}")
        raw_sessions = json.loads(out).get("sessions") or []

        sessions_out: List[Dict[str, Any]] = []
        focused_candidate: Optional[Dict[str, Any]] = None
        fallback_candidate: Optional[Dict[str, Any]] = None

        for s in raw_sessions:
            sid = s.get("session_id")
            slabel = s.get("label") or sid
            rc_i, out_i = run_rex(["session", "inspect", sid, "--json"], timeout=2.0)
            if rc_i != 0:
                continue
            info = json.loads(out_i)
            active_wid = info.get("active_window_id")
            windows_out = []
            for w in info.get("windows") or []:
                wid = w.get("window_id")
                wlabel = w.get("label") or wid
                focused_bid = w.get("focused_block_id")
                blocks_out = []
                for layer in w.get("layers") or []:
                    for b in layer.get("blocks") or []:
                        if b.get("creator_name") != "com.superlogical.terminal":
                            continue
                        bid = b.get("block_id")
                        btitle, bstatus, bcols = self._fetch_block_meta(bid)
                        item = {
                            "session_id": sid,
                            "session_label": slabel,
                            "window_id": wid,
                            "window_label": wlabel,
                            "block_id": bid,
                            "label": b.get("label") or "shell",
                            "title": btitle,
                            "status": bstatus,
                            "columns": bcols,
                            "is_focused": (wid == active_wid and bid == focused_bid),
                        }
                        blocks_out.append(item)
                        if item["is_focused"] and focused_candidate is None:
                            focused_candidate = item
                        if fallback_candidate is None:
                            fallback_candidate = item
                windows_out.append(
                    {
                        "window_id": wid,
                        "label": wlabel,
                        "is_active": wid == active_wid,
                        "focused_block_id": focused_bid,
                        "blocks": blocks_out,
                    }
                )
            sessions_out.append(
                {
                    "session_id": sid,
                    "label": slabel,
                    "active_window_id": active_wid,
                    "windows": windows_out,
                }
            )
        return sessions_out, (focused_candidate or fallback_candidate)

    def _resolve_target(
        self, sessions: List[Dict[str, Any]], auto_candidate: Optional[Dict[str, Any]]
    ) -> Optional[Dict[str, Any]]:
        with self.lock:
            mode = self.mode
            pin_bid = self.pinned_block_id

        if mode == "pin" and pin_bid:
            for s in sessions:
                for w in s["windows"]:
                    for b in w["blocks"]:
                        if b["block_id"] == pin_bid:
                            return b
        return auto_candidate

    def _compute_effective_font_size(
        self, canvas_w: int, terminal_cols: int, manual_size: int, auto_fit: bool, corner_inset: str, font_family: str
    ) -> int:
        if not auto_fit or terminal_cols <= 0:
            return manual_size
        side_ratio = CORNER_SIDE_RATIO.get(corner_inset, 0.042)
        usable_px = canvas_w - int(round(canvas_w * side_ratio)) * 2 - 12
        char_ratio = FONT_CHAR_RATIO.get(font_family, 0.61)
        fit = int(usable_px / max(1.0, terminal_cols * char_ratio))
        return max(11, min(28, fit))

    def _push_frame(self, payload: Dict[str, Any]) -> None:
        with self._pipeline_lock:
            proc = self._renderer_proc
            if not proc or proc.poll() is not None or proc.stdin is None:
                return
            line = json.dumps(payload, ensure_ascii=False) + "\n"
            try:
                proc.stdin.write(line.encode("utf-8"))
                proc.stdin.flush()
            except BrokenPipeError:
                pass

    def _render_now(self, raw_html: str, target: Optional[Dict[str, Any]], save_preview: bool) -> None:
        with self.lock:
            mode = self.mode
            w, _h = self.current_dimensions()
            manual_size = self.font_size
            auto_fit = self.auto_fit_width
            font_family = self.font_family
            line_spacing = self.line_spacing
            corner_inset = self.corner_inset
            alignment = self.alignment
            show_header = self.show_header
            show_clock = self.show_clock
            status_edge_glow = self.status_edge_glow
            theme = self.theme

        clock_str = datetime.now().strftime("%H:%M:%S")
        light_mode = theme == "paper"
        term_cols = (target.get("columns") or 80) if target else 80
        eff_size = self._compute_effective_font_size(w, term_cols, manual_size, auto_fit, corner_inset, font_family)

        with self.lock:
            self.effective_font_size = eff_size

        if not target:
            payload = {
                "title": "RexPiP",
                "subtitle": "No active terminal block found",
                "status": "idle",
                "statusText": "IDLE",
                "mode": mode,
                "clock": clock_str,
                "fontSize": eff_size,
                "fontFamily": font_family,
                "lineSpacing": line_spacing,
                "cornerInset": corner_inset,
                "alignment": alignment,
                "showHeader": show_header,
                "showClock": show_clock,
                "statusEdgeGlow": status_edge_glow,
                "theme": theme,
                "terminalCols": term_cols,
                "lines": [[{"t": "Open a terminal in Rex on Mac to start streaming.", "fg": "#64748B"}]],
                "savePng": str(self.preview_png) if save_preview else None,
            }
            self._push_frame(payload)
            return

        lines = parse_rex_html_to_lines(raw_html, w, eff_size, font_family, corner_inset, light_mode)
        short_title = target.get("title") or target.get("label") or "shell"
        subtitle = f"{target.get('session_label', '')} · {short_title}"
        payload = {
            "title": "Rex",
            "subtitle": subtitle,
            "status": target.get("status") or "live",
            "mode": mode,
            "clock": clock_str,
            "fontSize": eff_size,
            "fontFamily": font_family,
            "lineSpacing": line_spacing,
            "cornerInset": corner_inset,
            "alignment": alignment,
            "showHeader": show_header,
            "showClock": show_clock,
            "statusEdgeGlow": status_edge_glow,
            "theme": theme,
            "terminalCols": term_cols,
            "lines": lines,
            "savePng": str(self.preview_png) if save_preview else None,
        }
        self._push_frame(payload)

    def _poll_loop(self) -> None:
        last_discover = 0.0
        sessions: List[Dict[str, Any]] = []
        auto_candidate: Optional[Dict[str, Any]] = None
        first_preview_saved = False

        while not self._stop_event.is_set():
            loop_start = time.time()
            try:
                if (loop_start - last_discover) >= 1.5 or not sessions:
                    sessions, auto_candidate = self._discover_sessions()
                    last_discover = loop_start

                target = self._resolve_target(sessions, auto_candidate)
                with self.lock:
                    self.sessions = sessions
                    self._auto_candidate = auto_candidate
                    self.active_target = target
                    self.last_error = None
                    cfg_sig = (
                        f"{self.mode}|{self.aspect_ratio}|{self.auto_fit_width}|{self.font_size}|"
                        f"{self.font_family}|{self.line_spacing}|{self.corner_inset}|{self.alignment}|"
                        f"{self.show_header}|{self.show_clock}|{self.status_edge_glow}|{self.theme}"
                    )
                    show_hdr = self.show_header
                    show_clk = self.show_clock

                clock_sig = datetime.now().strftime("%H:%M:%S") if (show_hdr and show_clk) else ""

                if not target:
                    sig = f"empty|{cfg_sig}|{clock_sig}"
                    if sig != self._last_pushed_sig:
                        self._render_now("", None, save_preview=(not first_preview_saved))
                        first_preview_saved = True
                        self._last_pushed_sig = sig
                else:
                    bid = target["block_id"]
                    title, status, cols = self._fetch_block_meta(bid)
                    target["title"] = title
                    target["status"] = status
                    target["columns"] = cols

                    rc, raw_html = run_rex(
                        ["capture", "-b", bid, "--format=html", "--trim", "--unwrap"], timeout=2.0
                    )
                    if rc != 0:
                        raw_html = f'<div style="color:#F87171;">Capture failed: {html.escape(raw_html.strip())}</div>'

                    self._cached_html = raw_html
                    self._cached_block_id = bid

                    sig = f"{bid}|{status}|{cols}|{cfg_sig}|{clock_sig}|{hash(raw_html)}"
                    if sig != self._last_pushed_sig:
                        self._render_now(raw_html, target, save_preview=(not first_preview_saved))
                        first_preview_saved = True
                        self._last_pushed_sig = sig
                        with self.lock:
                            self.last_capture_ts = time.time()
            except Exception as exc:
                with self.lock:
                    self.last_error = str(exc)

            elapsed = time.time() - loop_start
            sleep_for = max(0.05, 0.25 - elapsed)
            self._wake_event.wait(sleep_for)
            self._wake_event.clear()

    def get_public_state(self, host_header: str) -> Dict[str, Any]:
        with self.lock:
            w, h = self.current_dimensions()
            return {
                "ok": True,
                "mode": self.mode,
                "aspect_ratio": self.aspect_ratio,
                "canvas_width": w,
                "canvas_height": h,
                "auto_fit_width": self.auto_fit_width,
                "font_size": self.font_size,
                "effective_font_size": self.effective_font_size,
                "font_family": self.font_family,
                "line_spacing": self.line_spacing,
                "corner_inset": self.corner_inset,
                "alignment": self.alignment,
                "show_header": self.show_header,
                "show_clock": self.show_clock,
                "status_edge_glow": self.status_edge_glow,
                "theme": self.theme,
                "render_seq": self.render_seq,
                "stream_generation": self.stream_generation,
                "pinned_block_id": self.pinned_block_id,
                "active_target": self.active_target,
                "sessions": self.sessions,
                "stream_path": "/hls/stream.m3u8",
                "tailscale_ip": self.tailscale_ip,
                "hls_ready": (self.hls_dir / "stream.m3u8").exists(),
                "last_capture_ts": self.last_capture_ts,
                "last_error": self.last_error,
                "host": host_header,
            }

    def update_config(self, body: Dict[str, Any]) -> Dict[str, Any]:
        need_restart_encoder = False
        need_immediate_render = False
        target_changed = False

        with self.lock:
            mode = body.get("mode")
            block_id = body.get("block_id")
            if mode in ("auto", "pin"):
                if self.mode != mode:
                    target_changed = True
                self.mode = mode
            if mode == "pin" and block_id:
                if self.pinned_block_id != block_id:
                    target_changed = True
                self.pinned_block_id = block_id
            elif mode == "auto":
                self.pinned_block_id = None

            if body.get("aspect_ratio") in ASPECT_DIMENSIONS and body["aspect_ratio"] != self.aspect_ratio:
                self.aspect_ratio = body["aspect_ratio"]
                self.stream_generation += 1
                need_restart_encoder = True
                need_immediate_render = True

            if isinstance(body.get("auto_fit_width"), bool):
                self.auto_fit_width = body["auto_fit_width"]
                need_immediate_render = True

            if "font_size" in body and body["font_size"] is not None:
                try:
                    self.font_size = max(11, min(28, int(body["font_size"])))
                    need_immediate_render = True
                except (ValueError, TypeError):
                    pass

            if body.get("font_family") in VALID_FONT_FAMILIES:
                self.font_family = body["font_family"]
                need_immediate_render = True
            if body.get("line_spacing") in VALID_LINE_SPACINGS:
                self.line_spacing = body["line_spacing"]
                need_immediate_render = True
            if body.get("corner_inset") in VALID_CORNER_INSETS:
                self.corner_inset = body["corner_inset"]
                need_immediate_render = True
            if body.get("alignment") in VALID_ALIGNMENTS:
                self.alignment = body["alignment"]
                need_immediate_render = True
            if isinstance(body.get("show_header"), bool):
                self.show_header = body["show_header"]
                need_immediate_render = True
            if isinstance(body.get("show_clock"), bool):
                self.show_clock = body["show_clock"]
                need_immediate_render = True
            if isinstance(body.get("status_edge_glow"), bool):
                self.status_edge_glow = body["status_edge_glow"]
                need_immediate_render = True
            if body.get("theme") in VALID_THEMES:
                self.theme = body["theme"]
                need_immediate_render = True

            self.render_seq += 1
            self._last_pushed_sig = ""
            sessions_snap = list(self.sessions)
            auto_snap = self._auto_candidate
            cached_target = self.active_target
            cached_html = self._cached_html
            seq = self.render_seq
            gen = self.stream_generation

        if need_restart_encoder:
            self._spawn_encoder_pipeline()

        def _render_and_wait_preview(raw_html: str, target_obj: Dict[str, Any]) -> None:
            prev_mtime = self.preview_png.stat().st_mtime_ns if self.preview_png.exists() else 0
            self._render_now(raw_html, target_obj, save_preview=True)
            deadline = time.time() + 0.08
            while time.time() < deadline:
                try:
                    if self.preview_png.exists() and self.preview_png.stat().st_mtime_ns != prev_mtime:
                        break
                except OSError:
                    pass
                time.sleep(0.005)

        if target_changed:
            new_target = self._resolve_target(sessions_snap, auto_snap)
            if new_target:
                bid = new_target["block_id"]
                title, status, cols = self._fetch_block_meta(bid)
                new_target["title"] = title
                new_target["status"] = status
                new_target["columns"] = cols
                rc, new_html = run_rex(
                    ["capture", "-b", bid, "--format=html", "--trim", "--unwrap"], timeout=1.5
                )
                if rc != 0:
                    new_html = f'<div style="color:#F87171;">Capture failed: {html.escape(new_html.strip())}</div>'
                with self.lock:
                    self.active_target = new_target
                    self._cached_html = new_html
                    self._cached_block_id = bid
                _render_and_wait_preview(new_html, new_target)
        elif need_immediate_render and cached_target and cached_html:
            _render_and_wait_preview(cached_html, cached_target)

        self._wake_event.set()
        with self.lock:
            w, h = self.current_dimensions()
            return {
                "ok": True,
                "mode": self.mode,
                "pinned_block_id": self.pinned_block_id,
                "aspect_ratio": self.aspect_ratio,
                "canvas_width": w,
                "canvas_height": h,
                "auto_fit_width": self.auto_fit_width,
                "font_size": self.font_size,
                "effective_font_size": self.effective_font_size,
                "font_family": self.font_family,
                "line_spacing": self.line_spacing,
                "corner_inset": self.corner_inset,
                "alignment": self.alignment,
                "show_header": self.show_header,
                "show_clock": self.show_clock,
                "status_edge_glow": self.status_edge_glow,
                "theme": self.theme,
                "render_seq": seq,
                "stream_generation": gen,
            }


def main() -> None:
    parser = argparse.ArgumentParser(description="RexPiP Mac Streaming Server")
    parser.add_argument("--host", default="0.0.0.0", help="Bind address (default 0.0.0.0)")
    parser.add_argument("--port", type=int, default=8787, help="Bind port (default 8787)")
    parser.add_argument("--preview-png", default="", help="Optional preview PNG path")
    args = parser.parse_args()

    hls_dir = Path(tempfile.mkdtemp(prefix="rexpip_hls_"))
    preview_png = Path(args.preview_png) if args.preview_png else (hls_dir / "preview.png")
    state = RexPiPState(hls_dir=hls_dir, preview_png=preview_png)
    state.start_pipeline()

    server = ThreadingHTTPServer((args.host, args.port), make_handler(state, WEB_INDEX_HTML))

    def shutdown_handler(_signum: int, _frame: Any) -> None:
        print("\n[RexPiP] Shutting down...", flush=True)
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, shutdown_handler)
    signal.signal(signal.SIGTERM, shutdown_handler)

    ts_ip = state.tailscale_ip
    print("============================================================", flush=True)
    print(" RexPiP Mac Streaming Server is LIVE (0.6s Low-Latency HLS)", flush=True)
    print(f"   Local     : http://127.0.0.1:{args.port}", flush=True)
    if ts_ip:
        print(f"   Tailscale : http://{ts_ip}:{args.port}", flush=True)
        print(f"   HLS URL   : http://{ts_ip}:{args.port}/hls/stream.m3u8", flush=True)
    print(f"   HLS Dir   : {hls_dir}", flush=True)
    print("============================================================", flush=True)

    try:
        server.serve_forever()
    finally:
        state.stop_pipeline()
        shutil.rmtree(hls_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
