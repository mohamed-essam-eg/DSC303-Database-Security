"""SRMS - Secure Student Records Management System (Premium UI, v6)

Requires: Python 3, pyodbc, Microsoft ODBC Driver for SQL Server (17 or 18).
Optional: Pillow (for round team photos in assets/team/<slug>.png|jpg).
Configure SERVER below, then run:  python SRMS_GUI_Premium6.py

All data operations call stored procedures; no direct table queries are used here.
"""
import math
import tkinter as tk
from datetime import date, datetime
from pathlib import Path
from tkinter import ttk, messagebox
import pyodbc

try:
    from PIL import Image, ImageDraw, ImageOps, ImageTk
except ImportError:
    Image = ImageDraw = ImageOps = ImageTk = None

SERVER = r"DESKTOP-IJ6OCE2\SQLEXPRESS"          # Change to your SQL Server instance
DATABASE = "SRMS_DB"
AVAILABLE_DRIVERS = pyodbc.drivers()
DRIVER = next((n for n in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server", "SQL Server")
               if n in AVAILABLE_DRIVERS), "ODBC Driver 18 for SQL Server")
TRUST_SERVER_CERTIFICATE = "yes"

# ----------------------------------------------------------------------------
# Design tokens
# ----------------------------------------------------------------------------
PAL = {
    "ink": "#0B1B3A",        # deep navy (sidebar / brand panel)
    "ink2": "#14294F",       # raised navy surface
    "ink3": "#1E3869",       # borders on navy
    "primary": "#3B5BDB",    # royal blue
    "primary_d": "#2F49B8",  # hover
    "accent": "#12B5A6",     # teal accent
    "gold": "#F5B83D",
    "bg": "#F3F6FC",         # app background
    "card": "#FFFFFF",
    "text": "#111B33",
    "muted": "#6B7794",
    "label": "#51607F",
    "line": "#E3E8F2",
    "soft": "#E8EDFF",       # soft primary tint
    "soft_h": "#D6DFFF",
    "ok": "#12A87A",
    "bad": "#E5484D",
    "bad_soft": "#FFE9EA",
}
TINTS = {  # icon badge colours: (background, foreground)
    "blue": ("#E7EDFF", "#3B5BDB"),
    "green": ("#DDF6EC", "#0E9F6E"),
    "violet": ("#EFE7FF", "#7048E8"),
    "orange": ("#FFEBDD", "#E8590C"),
    "teal": ("#DDF5F3", "#0C8F86"),
}
FONT = "Segoe UI"

# The four levels of dbo.SecurityLevels, in its own words.
CLASSIFICATION = {
    0: ("Unclassified", "غير مصنّف"),
    1: ("Confidential", "خاص"),
    2: ("Secret", "سري"),
    3: ("Top Secret", "سري للغاية"),
}
# Classification of the data each view displays. Secret (2) and Top Secret (3) data
# may not be copied, cut, pasted or exported out of the system.
VIEW_LEVEL = {
    "courses": 0,       # dbo.Course.ClassificationLevel DEFAULT 0 (Unclassified)
    "requests": 0,      # dbo.RoleRequests has no classification column
    "profile": 1,       # profile columns are Confidential
    "grades": 2,        # dbo.Grades.ClassificationLevel DEFAULT 2 (Secret)
    "attendance": 2,    # dbo.Attendance.ClassificationLevel DEFAULT 2 (Secret)
    "statistics": 2,    # course averages are computed from Secret grades
    "users": 3,         # account, role and clearance records are Top Secret
}


def _mix(c1, c2, t):
    a = [int(c1[i:i + 2], 16) for i in (1, 3, 5)]
    b = [int(c2[i:i + 2], 16) for i in (1, 3, 5)]
    return "#%02x%02x%02x" % tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


class HoverButton(tk.Label):
    """Flat, modern button with hover feedback."""

    def __init__(self, master, text, command=None, bg=PAL["primary"], fg="white", hover=None,
                 font=(FONT, 10, "bold"), padx=18, pady=10, **kw):
        super().__init__(master, text=text, bg=bg, fg=fg, font=font, padx=padx, pady=pady,
                         cursor="hand2", **kw)
        self._bg, self._hover, self._cmd = bg, hover or bg, command
        self.bind("<Enter>", lambda _e: self.configure(bg=self._hover))
        self.bind("<Leave>", lambda _e: self.configure(bg=self._bg))
        self.bind("<Button-1>", self._click)

    def _click(self, _event):
        if self._cmd:
            self._cmd()


class SRMSApp:
    def __init__(self, root):
        self.root = root
        self.root.title("Secure Student Records Management System")
        self.root.geometry("1260x800")
        self.root.minsize(1100, 740)
        self.lang = "en"
        self.configure_theme()
        self.root.bind_all("<Button-3>", self._show_clipboard_menu)
        self.root.bind_all("<Control-Insert>", lambda e: self._clipboard_shortcut(e, "<<Copy>>"))
        self.root.bind_all("<Shift-Insert>", lambda e: self._clipboard_shortcut(e, "<<Paste>>"))
        self.root.bind_all("<Shift-Delete>", lambda e: self._clipboard_shortcut(e, "<<Cut>>"))
        self.username = None
        self.role = None
        self.clearance = None
        self.student_id = None
        self.conn = None
        self.login_screen()

    # ------------------------------------------------------------------ data
    def connect(self):
        if self.conn is None:
            cs = (f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE={DATABASE};"
                  "Trusted_Connection=yes;TrustServerCertificate=" + TRUST_SERVER_CERTIFICATE + ";")
            try:
                self.conn = pyodbc.connect(cs, autocommit=False, timeout=8)
            except pyodbc.Error as exc:
                raise RuntimeError(
                    "Could not connect to SQL Server. Check that SQL Server service is running, "
                    "SERVER matches the Server name in SSMS, database SRMS_DB exists, and "
                    "a SQL Server ODBC driver (17 or 18) is installed.\n\nDetails: " + str(exc)
                ) from exc
        return self.conn

    def call_proc(self, sql, params=(), fetch=True):
        conn = self.connect()
        cur = conn.cursor()
        cur.execute(sql, params)
        rows = []
        if fetch and cur.description:
            rows = cur.fetchall()
            columns = [c[0] for c in cur.description]
        else:
            columns = []
        conn.commit()
        cur.close()
        return columns, rows

    # ----------------------------------------------------------------- basics
    def clear(self):
        pending = getattr(self, "_admin_poll_id", None)
        if pending is not None:
            try:
                self.root.after_cancel(pending)
            except tk.TclError:
                pass
            self._admin_poll_id = None
        for w in self.root.winfo_children():
            w.destroy()

    def tr(self, english, arabic):
        return arabic if self.lang == "ar" else english

    def al(self):
        """Anchor for text alignment depending on language direction."""
        return "e" if self.lang == "ar" else "w"

    def toggle_language(self):
        self.lang = "ar" if self.lang == "en" else "en"
        if self.role is None:
            self.login_screen()
        else:
            self.dashboard()

    def configure_theme(self):
        self.colors = PAL
        self.root.configure(bg=PAL["bg"])
        self.root.option_add("*TCombobox*Listbox.font", (FONT, 10))
        style = ttk.Style(self.root)
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass
        style.configure("TFrame", background=PAL["bg"])
        style.configure("TLabel", background=PAL["bg"], foreground=PAL["text"], font=(FONT, 10))
        style.configure("TEntry", padding=(10, 7), fieldbackground="#FFFFFF", foreground=PAL["text"],
                        bordercolor=PAL["line"], lightcolor=PAL["line"], darkcolor=PAL["line"],
                        insertcolor=PAL["text"], font=(FONT, 11))
        style.map("TEntry", bordercolor=[("focus", PAL["primary"])], lightcolor=[("focus", PAL["primary"])],
                  darkcolor=[("focus", PAL["primary"])], fieldbackground=[("disabled", "#EEF1F7")])
        style.configure("TCombobox", padding=(8, 7), fieldbackground="#FFFFFF", bordercolor=PAL["line"],
                        lightcolor=PAL["line"], darkcolor=PAL["line"], arrowcolor=PAL["primary"], font=(FONT, 11))
        style.map("TCombobox", fieldbackground=[("readonly", "#FFFFFF")], bordercolor=[("focus", PAL["primary"])])
        style.configure("Card.TCheckbutton", background=PAL["card"], foreground=PAL["label"], font=(FONT, 9))
        style.map("Card.TCheckbutton", background=[("active", PAL["card"])])
        style.configure("Treeview", rowheight=36, font=(FONT, 10), background="#FFFFFF", fieldbackground="#FFFFFF",
                        foreground=PAL["text"], borderwidth=0)
        style.map("Treeview", background=[("selected", PAL["soft_h"])], foreground=[("selected", PAL["ink"])])
        style.configure("Treeview.Heading", font=(FONT, 9, "bold"), background=PAL["ink"], foreground="#FFFFFF",
                        padding=(10, 9), borderwidth=0, relief="flat")
        style.map("Treeview.Heading", background=[("active", PAL["ink2"])])
        style.configure("Vertical.TScrollbar", background=PAL["line"], troughcolor=PAL["bg"], bordercolor=PAL["bg"],
                        arrowcolor=PAL["muted"])
        style.configure("Horizontal.TScrollbar", background=PAL["line"], troughcolor=PAL["bg"], bordercolor=PAL["bg"],
                        arrowcolor=PAL["muted"])

    # ----------------------------------------------------- classification
    def view_level(self, view):
        """Classification of the data a view displays, as dbo.SecurityLevels names it."""
        return VIEW_LEVEL.get(view, 0)

    def classified(self, level):
        """Secret (2) and Top Secret (3) data may not leave the system."""
        return level >= 2

    def classification_name(self, level):
        english, arabic = CLASSIFICATION.get(level, CLASSIFICATION[0])
        return self.tr(english, arabic)

    def mark_classified(self, container, level):
        """Mark the frame that holds the data, then block clipboard keys inside it."""
        container._classification_level = level
        self._guard_widgets(container, level)

    def _widget_level(self, widget):
        """Classification of the container a widget sits in: walk up the master chain.

        The level lives on the frame that holds the data, never on the window, so a
        classified view cannot mark anything else. No marked ancestor means Unclassified.
        """
        node = widget
        while node is not None:
            level = getattr(node, "__dict__", {}).get("_classification_level")
            if level is not None:
                return level
            node = getattr(node, "master", None)
        return 0

    def _banner_in(self, widget):
        """The notice strip of the view a widget belongs to (the root window when it has none)."""
        node = widget
        while node is not None:
            holder = node.__dict__.get("_flash_holder")
            if holder is not None:
                return holder
            node = getattr(node, "master", None)
        try:
            return widget.winfo_toplevel() if widget is not None else self.root
        except tk.TclError:
            return self.root

    def flash(self, holder, text, kind="bad"):
        """Show a short notice inside the view that produced it, then remove it.

        No dialog and no focus change: a modal box pulls focus and the child window
        loses stacking, which made the refusal look detached from its own view.
        """
        bg, fg, border, icon = {
            "bad": (PAL["bad_soft"], PAL["bad"], "#FFD5D7", "⚠"),
            "ok": ("#EAF8F1", PAL["ok"], "#CBEDDD", "✓"),
        }[kind]
        bar = holder.__dict__.get("_flash_bar")
        if bar is None or not bar.winfo_exists():
            bar = tk.Frame(holder, bg=bg, highlightthickness=1, highlightbackground=border)
            bar.pack(fill="x", pady=(0, 10))
            bar._label = tk.Label(bar, bg=bg, fg=fg, font=(FONT, 9, "bold"), anchor=self.al(),
                                  justify="left" if self.lang == "en" else "right", wraplength=860)
            bar._label.pack(fill="x", padx=14, pady=9)
            holder._flash_bar = bar
        bar.configure(bg=bg, highlightbackground=border)
        bar._label.configure(text=icon + "  " + text, bg=bg, fg=fg)
        job = bar.__dict__.get("_flash_job")
        if job is not None:
            try:
                self.root.after_cancel(job)
            except tk.TclError:
                pass
        bar._flash_job = self.root.after(5000, lambda: self._clear_flash(holder))

    def _clear_flash(self, holder):
        bar = holder.__dict__.pop("_flash_bar", None)
        if bar is not None:
            try:
                bar.destroy()
            except tk.TclError:
                pass

    def _guard_widgets(self, container, level):
        """Widget bindings run before the class bindings, so Ctrl+C / Ctrl+V cannot slip through."""
        def walk(widget):
            if isinstance(widget, (tk.Entry, ttk.Entry, ttk.Combobox, tk.Text)):
                def block(_event, target=widget):
                    self._blocked_clipboard(level, target)
                    return "break"

                for seq in ("<Control-c>", "<Control-C>", "<Control-x>", "<Control-X>",
                            "<Control-v>", "<Control-V>", "<Control-Insert>", "<Shift-Insert>",
                            "<Shift-Delete>", "<Button-3>"):
                    widget.bind(seq, block)
            for child in widget.winfo_children():
                walk(child)

        walk(container)

    def _blocked_clipboard(self, level, widget=None):
        name = self.classification_name(level)
        self.flash(self._banner_in(widget),
                   self.tr(f"Copying is blocked: {name} data cannot be copied, cut or pasted.",
                           f"النسخ ممنوع: لا يمكن نسخ أو قص أو لصق بيانات {name}."), "bad")

    # ---------------------------------------------------------- clipboard
    def _clipboard_shortcut(self, event, virtual_event):
        widget = event.widget
        if isinstance(widget, (tk.Entry, ttk.Entry, ttk.Combobox, tk.Text)):
            level = self._widget_level(widget)
            if self.classified(level):
                self._blocked_clipboard(level, widget)
                return "break"
            widget.event_generate(virtual_event)
            return "break"

    def _show_clipboard_menu(self, event):
        widget = event.widget
        if not isinstance(widget, (tk.Entry, ttk.Entry, ttk.Combobox, tk.Text)):
            return
        level = self._widget_level(widget)
        if self.classified(level):
            self._blocked_clipboard(level, widget)
            return "break"
        menu = tk.Menu(self.root, tearoff=0)
        menu.add_command(label=self.tr("Cut", "قص"), command=lambda: widget.event_generate("<<Cut>>"))
        menu.add_command(label=self.tr("Copy", "نسخ"), command=lambda: widget.event_generate("<<Copy>>"))
        menu.add_command(label=self.tr("Paste", "لصق"), command=lambda: widget.event_generate("<<Paste>>"))
        menu.tk_popup(event.x_root, event.y_root)
        menu.grab_release()
        return "break"

    # ---------------------------------------------------------- UI helpers
    def btn(self, parent, text, command, kind="primary", **kw):
        kinds = {
            "primary": dict(bg=PAL["primary"], fg="white", hover=PAL["primary_d"]),
            "soft": dict(bg=PAL["soft"], fg=PAL["primary"], hover=PAL["soft_h"]),
            "success": dict(bg=PAL["ok"], fg="white", hover="#0E8E67"),
            "danger": dict(bg=PAL["bad_soft"], fg=PAL["bad"], hover="#FFD5D7"),
            "dark": dict(bg=PAL["ink2"], fg="#DCE6F7", hover=PAL["ink3"]),
        }
        return HoverButton(parent, text, command, **{**kinds[kind], **kw})

    def field(self, parent, label, show=None, value="", width=34):
        tk.Label(parent, text=label.upper(), bg=PAL["card"], fg=PAL["label"], font=(FONT, 8, "bold"),
                 anchor=self.al()).pack(fill="x", pady=(12, 5))
        entry = ttk.Entry(parent, width=width, show=show or "")
        if value:
            entry.insert(0, value)
        entry.pack(fill="x")
        return entry

    def combo(self, parent, label, values, value):
        tk.Label(parent, text=label.upper(), bg=PAL["card"], fg=PAL["label"], font=(FONT, 8, "bold"),
                 anchor=self.al()).pack(fill="x", pady=(12, 5))
        box = ttk.Combobox(parent, values=values, state="readonly", width=32)
        box.set(value)
        box.pack(fill="x")
        return box

    def course_options(self):
        """Course choices for the dialogs, as 'id — name'. Empty when the list is unavailable."""
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_GetPublicCourses}")
        except Exception:
            return []
        names = [str(c).lower() for c in cols]
        id_at = next((i for i, c in enumerate(names) if "id" in c), 0)
        name_at = next((i for i, c in enumerate(names) if "name" in c or "title" in c), None)
        options = []
        for row in rows:
            course = self.cell(row[id_at]) if id_at < len(row) else ""
            title = self.cell(row[name_at]) if name_at is not None and name_at < len(row) else ""
            if course:
                options.append(f"{course} — {title}" if title else course)
        return options

    def course_field(self, parent, label, options):
        """Course field: a dropdown of known courses that also accepts a typed id or name."""
        tk.Label(parent, text=label.upper(), bg=PAL["card"], fg=PAL["label"], font=(FONT, 8, "bold"),
                 anchor=self.al()).pack(fill="x", pady=(12, 5))
        box = ttk.Combobox(parent, values=options, width=32)
        box.pack(fill="x")
        return box

    def course_id(self, text, options):
        """Course id from what was typed: an id, an 'id — name' choice, or a course name."""
        raw = (text or "").strip()
        if not raw:
            raise ValueError(self.tr("Choose a course, or type its id or name.",
                                     "اختر مقررًا، أو اكتب رقمه أو اسمه."))
        for candidate in (raw, raw.split("—")[0], raw.split("-")[0]):
            if candidate.strip().isdigit():
                return int(candidate.strip())
        wanted = raw.casefold()
        for option in options:
            course, _sep, title = option.partition("—")
            if title.strip().casefold() == wanted:
                return int(course.strip())
        raise ValueError(self.tr(f"No course matches '{raw}'. Choose one from the list or type its id.",
                                 f"لا يوجد مقرر مطابق لـ '{raw}'. اختر من القائمة أو اكتب رقم المقرر."))

    def whole_number(self, text, english, arabic):
        """Whole number typed by the user, with a readable message instead of a traceback."""
        raw = (text or "").strip()
        if not raw.isdigit():
            raise ValueError(self.tr(f"{english} must be a whole number, for example 12.",
                                     f"{arabic} يجب أن يكون رقمًا صحيحًا، مثال 12."))
        return int(raw)

    def decimal_number(self, text, english, arabic):
        """Decimal number typed by the user, with a readable message instead of a traceback."""
        try:
            return float((text or "").strip())
        except ValueError:
            raise ValueError(self.tr(f"{english} must be a number, for example 85.5.",
                                     f"{arabic} يجب أن يكون رقمًا، مثال 85.5.")) from None

    def hint(self, parent, text):
        lab = tk.Label(parent, text=text, bg=PAL["card"], fg=PAL["muted"], font=(FONT, 8), anchor=self.al(),
                       justify="left" if self.lang == "en" else "right", wraplength=360)
        lab.pack(fill="x", pady=(5, 0))
        return lab

    def dialog(self, title, subtitle, parent=None, width=460):
        parent = parent or self.root
        win = tk.Toplevel(parent)
        win.title(title)
        win.configure(bg=PAL["bg"])
        win.resizable(False, False)
        band = tk.Frame(win, bg=PAL["ink"])
        band.pack(fill="x")
        tk.Label(band, text=title, bg=PAL["ink"], fg="white", font=(FONT, 16, "bold"), anchor="w").pack(
            fill="x", padx=26, pady=(20, 2))
        tk.Label(band, text=subtitle, bg=PAL["ink"], fg="#9FB3D6", font=(FONT, 9), anchor="w").pack(
            fill="x", padx=26, pady=(0, 18))
        tk.Frame(band, bg=PAL["accent"], height=3).pack(fill="x")
        body = tk.Frame(win, bg=PAL["card"], padx=28, pady=14, width=width)
        body.pack(fill="both", expand=True)
        return win, body

    def present(self, win, parent=None, size=None, modal=True):
        parent = parent or self.root
        win.update_idletasks()
        w, h = size if size else (max(win.winfo_reqwidth(), 460), win.winfo_reqheight())
        x = parent.winfo_rootx() + (parent.winfo_width() - w) // 2
        y = parent.winfo_rooty() + (parent.winfo_height() - h) // 2
        win.geometry(f"{w}x{h}+{max(0, x)}+{max(0, y)}")
        win.bind("<Escape>", lambda _e: win.destroy())
        if modal:
            win.transient(parent)
            try:
                win.grab_set()
            except tk.TclError:
                pass
        win.focus_set()

    def cell(self, value):
        """Readable text for one cell: SQL datetimes without microseconds, bits as Yes/No."""
        if value is None:
            return ""
        if isinstance(value, datetime):
            return value.strftime("%Y-%m-%d %H:%M")
        if isinstance(value, date):
            return value.strftime("%Y-%m-%d")
        if isinstance(value, bool):
            return self.tr("Yes", "نعم") if value else self.tr("No", "لا")
        return str(value)

    @staticmethod
    def _is_number(text):
        try:
            float(text)
            return True
        except ValueError:
            return False

    def fit_size(self, width, height):
        """Keep a window inside the screen it is running on."""
        return (min(width, self.root.winfo_screenwidth() - 80),
                min(height, self.root.winfo_screenheight() - 120))

    def build_table(self, parent, columns, rows):
        """Searchable, zebra-striped, read-only table. Returns the Treeview."""
        columns = list(columns)
        wrap = tk.Frame(parent, bg=PAL["bg"])
        wrap.pack(fill="both", expand=True)
        bar = tk.Frame(wrap, bg=PAL["bg"])
        bar.pack(fill="x", pady=(0, 10))
        search_var = tk.StringVar()
        search = ttk.Entry(bar, textvariable=search_var, width=32)
        search.pack(side="left", ipady=1)
        tk.Label(bar, text="🔍  " + self.tr("Type to filter rows", "اكتب للبحث داخل الجدول"), bg=PAL["bg"],
                 fg=PAL["muted"], font=(FONT, 9)).pack(side="left", padx=12)
        count = tk.Label(bar, bg=PAL["bg"], fg=PAL["primary"], font=(FONT, 9, "bold"))
        count.pack(side="right")

        box = tk.Frame(wrap, bg=PAL["card"], highlightthickness=1, highlightbackground=PAL["line"])
        box.pack(fill="both", expand=True)
        tree = ttk.Treeview(box, columns=columns, show="headings", selectmode="browse")
        vs = ttk.Scrollbar(box, orient="vertical", command=tree.yview)
        hs = ttk.Scrollbar(box, orient="horizontal", command=tree.xview)
        tree.configure(yscrollcommand=vs.set, xscrollcommand=hs.set)
        tree.grid(row=0, column=0, sticky="nsew")
        vs.grid(row=0, column=1, sticky="ns")
        hs.grid(row=1, column=0, sticky="ew")
        box.grid_rowconfigure(0, weight=1)
        box.grid_columnconfigure(0, weight=1)
        tree.tag_configure("odd", background="#F6F8FE")
        tree.tag_configure("even", background="#FFFFFF")
        # Classified records are read-only: no copy shortcuts on the table.
        for seq in ("<Control-c>", "<Control-C>", "<Control-Insert>"):
            tree.bind(seq, lambda _e: "break")

        data = [[self.cell(v) for v in r] for r in rows]
        for i, col in enumerate(columns):
            sample = max([len(r[i]) for r in data[:60]] + [len(col)])
            numbers = bool(data) and any(r[i] for r in data) and all(self._is_number(r[i]) for r in data if r[i])
            anchor = "e" if numbers else "w"
            tree.heading(col, text=col, anchor=anchor)
            tree.column(col, width=max(110, min(280, sample * 9 + 28)), anchor=anchor)

        def fill(*_):
            q = search_var.get().strip().lower()
            tree.delete(*tree.get_children())
            n = 0
            for r in data:
                if q and not any(q in v.lower() for v in r):
                    continue
                tree.insert("", "end", values=r, tags=("odd" if n % 2 else "even",))
                n += 1
            count.configure(text=self.tr(f"{n} record(s)", f"{n} سجل") if n else self.tr("No records", "لا توجد سجلات"))

        search_var.trace_add("write", fill)
        fill()
        return tree

    def show_rows(self, title, columns, rows, subtitle=None, view=None):
        level = self.view_level(view)
        win = tk.Toplevel(self.root)
        win.title(title)
        win.configure(bg=PAL["bg"])
        win.minsize(760, 420)
        band = tk.Frame(win, bg=PAL["ink"])
        band.pack(fill="x")
        tk.Label(band, text=title, bg=PAL["ink"], fg="white", font=(FONT, 16, "bold")).pack(
            anchor="w", padx=26, pady=(18, 2))
        tk.Label(band, text=subtitle or self.tr("Read-only view  •  Access is enforced by the database",
                                                 "عرض للقراءة فقط • الصلاحيات تحكمها قاعدة البيانات"),
                 bg=PAL["ink"], fg="#9FB3D6", font=(FONT, 9)).pack(anchor="w", padx=26, pady=(0, 16))
        tk.Frame(band, bg=PAL["accent"], height=3).pack(fill="x")
        body = tk.Frame(win, bg=PAL["bg"], padx=22, pady=18)
        body.pack(fill="both", expand=True)
        # Notice strip and footer are packed before the table, so the table takes what is
        # left instead of pushing the badge and the Export control out of the window.
        holder = tk.Frame(body, bg=PAL["bg"])
        holder.pack(fill="x")
        body._flash_holder = holder
        footer = tk.Frame(body, bg=PAL["bg"])
        footer.pack(side="bottom", fill="x", pady=(12, 0))
        if self.classified(level):
            badge = self.tr("Classification", "التصنيف") + ": " + self.classification_name(level)
            tk.Label(footer, text="🔒  " + badge, bg=PAL["bad_soft"], fg=PAL["bad"], font=(FONT, 9, "bold"),
                     padx=10, pady=6).pack(side="left" if self.lang == "ar" else "right")
        self.btn(footer, "⬇  " + self.tr("Export", "تصدير"), lambda: self.export_rows(level, footer), "soft").pack(
            side="right" if self.lang == "ar" else "left")
        self.build_table(body, columns, rows)
        # Secret / Top Secret views: no copy, cut or paste, and no export.
        if self.classified(level):
            self.mark_classified(body, level)
        self.present(win, size=self.fit_size(1000, 280 + min(max(len(rows), 1), 10) * 36), modal=False)
        return win

    def export_rows(self, level, widget=None):
        """Export the rows on screen. Secret and Top Secret data are refused."""
        holder = self._banner_in(widget)
        if self.classified(level):
            name = self.classification_name(level)
            self.flash(holder, self.tr(
                f"Export blocked: {name} data cannot be downloaded, exported, saved, printed or copied out of SRMS.",
                f"التصدير ممنوع: لا يمكن تنزيل بيانات {name} أو تصديرها أو حفظها أو طباعتها أو نسخها خارج SRMS."), "bad")
            return
        self.flash(holder, self.tr(
            f"Export is not implemented yet. This view is {self.classification_name(level)}, so exporting it is allowed.",
            f"التصدير غير مُنفَّذ بعد. هذا العرض {self.classification_name(level)}، لذا تصديره مسموح."), "ok")

    # ----------------------------------------------------------------- login
    def login_screen(self):
        self.clear()
        rtl = self.lang == "ar"
        self.root.configure(bg=PAL["bg"])
        shell = tk.Frame(self.root, bg=PAL["bg"])
        shell.pack(fill="both", expand=True, padx=26, pady=22)
        card = tk.Frame(shell, bg=PAL["card"], highlightthickness=1, highlightbackground=PAL["line"])
        card.pack(fill="both", expand=True)

        # ---- brand panel
        brand = tk.Frame(card, bg=PAL["ink"], width=540)
        brand.pack(side="right" if rtl else "left", fill="y")
        brand.pack_propagate(False)
        art = tk.Canvas(brand, width=540, height=200, bg=PAL["ink"], highlightthickness=0)
        art.pack(fill="x")
        for y in range(200):
            art.create_line(0, y, 540, y, fill=_mix("#0B1B3A", "#1B3F86", y / 200))
        art.create_oval(340, -90, 600, 170, fill="#1D3B78", outline="")
        art.create_oval(395, -50, 575, 130, fill="#27509F", outline="")
        art.create_oval(440, -12, 530, 78, fill=PAL["accent"], outline="", tags="hero_glow")
        art.create_oval(400, 150, 414, 164, fill=PAL["gold"], outline="", tags="float_dot")
        art.create_oval(300, 40, 308, 48, fill="#6E8CF5", outline="")
        art.create_rectangle(38, 38, 82, 82, fill=PAL["primary"], outline="")
        art.create_text(60, 60, text="S", fill="white", font=(FONT, 22, "bold"))
        art.create_text(98, 52, anchor="w", text="SRMS", fill="white", font=(FONT, 30, "bold"))
        art.create_text(100, 84, anchor="w", text=self.tr("SECURE STUDENT RECORDS", "نظام سجلات الطلاب الآمن"),
                        fill="#A9BCDD", font=(FONT, 9, "bold"))
        art.create_text(40, 150, anchor="w", text=self.tr("One team. One secure academic workspace.",
                                                          "فريق واحد.. ومساحة أكاديمية آمنة."),
                        fill="#DCE6F7", font=(FONT, 11))
        self._hero_art = art
        self._hero_phase = 0

        tk.Label(brand, text=self.tr("OUR PROJECT TEAM", "فريق المشروع"), bg=PAL["ink"], fg=PAL["accent"],
                 font=(FONT, 9, "bold")).pack(anchor=self.al(), padx=40, pady=(26, 10))

        people = [
            ("mohamed_essam", "Mohamed Essam", "محمد عصام", "#4169E1", False),
            ("mohamed_hussein", "Mohamed Hussein", "محمد حسين", "#19A6A6", False),
            ("mariam_mohamed", "Mariam Mohamed", "مريم محمد", "#7657D6", True),
            ("abdullah_hamada", "Abdullah Hamada", "عبدالله حمادة", "#E58D45", False),
            ("abdulaziz_ahmed", "Abdelaziz Ahmed", "عبدالعزيز أحمد", "#D65F7A", False),
            ("basant_saleh", "Basant Saleh", "بسنت صالح", "#39A878", True),
        ]
        self._team_photos = []
        grid = tk.Frame(brand, bg=PAL["ink"])
        grid.pack(fill="x", padx=32)
        for index, (slug, en, ar, color, fem) in enumerate(people):
            row, col = divmod(index, 3)
            tile = tk.Canvas(grid, width=150, height=118, bg=PAL["ink"], highlightthickness=0)
            tile.grid(row=row, column=col, padx=3, pady=4, sticky="nsew")
            self._draw_round_rect(tile, 2, 2, 148, 116, 18, fill=PAL["ink2"], outline=PAL["ink3"])
            avatar = tk.Canvas(tile, width=58, height=58, bg=PAL["ink2"], highlightthickness=0)
            photo = self._load_team_photo(slug)
            if photo is not None:
                avatar.create_image(29, 29, image=photo)
                self._team_photos.append(photo)
            else:
                self._draw_cartoon_avatar(avatar, PAL["ink2"], fem, index)
            tile.create_window(75, 40, window=avatar)
            lab = tk.Label(tile, text=self.tr(en, ar), bg=PAL["ink2"], fg="#E7EDF7", font=(FONT, 8, "bold"),
                           wraplength=136, justify="center")
            tile.create_window(75, 92, window=lab, width=136)
            grid.grid_columnconfigure(col, weight=1, uniform="team")
        tk.Label(brand, text=self.tr("DATABASE SECURITY  •  TERM PROJECT", "أمن قواعد البيانات  •  مشروع الترم"),
                 bg=PAL["ink"], fg="#7F94B8", font=(FONT, 8, "bold")).pack(side="bottom", anchor=self.al(),
                                                                         padx=40, pady=18)

        # ---- form panel
        area = tk.Frame(card, bg=PAL["card"])
        area.pack(side="left" if rtl else "right", fill="both", expand=True)
        top = tk.Frame(area, bg=PAL["card"])
        top.pack(fill="x", padx=26, pady=(20, 0))
        self.btn(top, self.tr("العربية", "English"), self.toggle_language, "soft", pady=7, padx=14).pack(
            side="left" if rtl else "right")

        form = tk.Frame(area, bg=PAL["card"], width=400)
        form.place(relx=0.5, rely=0.5, anchor="center")
        justify = "right" if rtl else "left"
        badge = tk.Label(form, text="🔒", bg=PAL["soft"], fg=PAL["primary"], font=("Segoe UI Emoji", 18),
                         width=3, pady=8)
        badge.pack(anchor=self.al(), pady=(0, 18))
        tk.Label(form, text=self.tr("Welcome back", "أهلًا بعودتك"), bg=PAL["card"], fg=PAL["ink"],
                 font=(FONT, 28, "bold"), anchor=self.al()).pack(fill="x")
        tk.Label(form, text=self.tr("Sign in to access your role-based workspace.",
                                    "سجّل دخولك للوصول إلى مساحة العمل الخاصة بدورك."),
                 bg=PAL["card"], fg=PAL["muted"], font=(FONT, 10), anchor=self.al(), justify=justify,
                 wraplength=400).pack(fill="x", pady=(6, 14))
        tk.Label(form, text=self.tr("USERNAME", "اسم الدخول"), bg=PAL["card"], fg=PAL["label"],
                 font=(FONT, 8, "bold"), anchor=self.al()).pack(fill="x", pady=(10, 6))
        self.user_entry = ttk.Entry(form, width=40)
        self.user_entry.pack(fill="x", ipady=4)
        tk.Label(form, text=self.tr("PASSWORD", "كلمة المرور"), bg=PAL["card"], fg=PAL["label"],
                 font=(FONT, 8, "bold"), anchor=self.al()).pack(fill="x", pady=(16, 6))
        self.pass_entry = ttk.Entry(form, width=40, show="●")
        self.pass_entry.pack(fill="x", ipady=4)
        self.remember_var = tk.BooleanVar(value=False)
        ttk.Checkbutton(form, text=self.tr("Show password", "إظهار كلمة المرور"), variable=self.remember_var,
                        style="Card.TCheckbutton", command=self.toggle_password).pack(anchor=self.al(), pady=12)
        self.signin_btn = self.btn(form, self.tr("Sign in  →", "←  تسجيل الدخول"), self.login, "primary",
                                   font=(FONT, 11, "bold"), pady=13)
        self.signin_btn.pack(fill="x", pady=(6, 14))
        tk.Label(form, text=self.tr("Right-click for copy/paste, or use Ctrl+Insert / Shift+Insert.",
                                    "كليك يمين للنسخ واللصق، أو Ctrl+Insert للنسخ وShift+Insert للصق."),
                 bg=PAL["card"], fg=PAL["muted"], font=(FONT, 8), anchor=self.al(), justify=justify,
                 wraplength=400).pack(fill="x")
        tk.Label(area, text="🛡  " + self.tr("Protected by database-enforced role-based access control",
                                            "محمي بنظام صلاحيات تفرضه قاعدة البيانات"),
                 bg=PAL["card"], fg=PAL["muted"], font=(FONT, 8)).pack(side="bottom", pady=16)

        self.user_entry.bind("<Return>", lambda _e: self.pass_entry.focus_set())
        self.pass_entry.bind("<Return>", lambda _e: self.login())
        self.user_entry.focus_set()
        self._animate_login_art()

    def _animate_login_art(self, art=None):
        art = art or getattr(self, "_hero_art", None)
        try:
            if art is None or art is not getattr(self, "_hero_art", None) or not art.winfo_exists():
                return
            self._hero_phase = (self._hero_phase + 1) % 80
            phase = self._hero_phase / 80 * 6.28318
            radius = 42 + int((math.sin(phase) + 1) * 4)
            art.coords("hero_glow", 485 - radius, 33 - radius, 485 + radius, 33 + radius)
            x = 407 + int(18 * math.sin(phase * 0.5))
            art.coords("float_dot", x - 7, 150, x + 7, 164)
            self.root.after(90, lambda: self._animate_login_art(art))
        except tk.TclError:
            return

    def _draw_cartoon_avatar(self, canvas, background, feminine_style=False, variant=0):
        """Draw one of six distinct, friendly team avatars with native Tk shapes."""
        skin_tones = ["#DDA786", "#F0C7A6", "#C88E6B", "#E5B593", "#B97854", "#F2C7A5"]
        hair_tones = ["#312722", "#182A3B", "#4A3025", "#242126", "#493329", "#35251F"]
        shirt_tones = ["#FFF4D6", "#E8F5FF", "#FFE5F0", "#E3F5EF", "#F0E8FF", "#FFF0D8"]
        skin, hair, shirt = skin_tones[variant % 6], hair_tones[variant % 6], shirt_tones[variant % 6]
        canvas.create_oval(2, 2, 56, 56, fill=background, outline="")
        canvas.create_polygon(8, 62, 14, 40, 24, 36, 34, 36, 45, 40, 52, 62, fill=shirt, outline="")
        canvas.create_rectangle(25, 34, 33, 43, fill=skin, outline="")
        if feminine_style:
            canvas.create_oval(12, 7, 46, 49, fill=hair, outline="")
            canvas.create_oval(17, 12, 41, 42, fill=skin, outline="")
            if variant == 2:
                canvas.create_oval(12, 18, 21, 48, fill=hair, outline="")
                canvas.create_oval(37, 16, 46, 47, fill=hair, outline="")
                canvas.create_arc(15, 7, 44, 32, start=0, extent=180, fill=hair, outline="")
                canvas.create_oval(39, 14, 45, 20, fill="#FFD166", outline="")
            else:
                canvas.create_arc(16, 7, 43, 34, start=0, extent=180, fill=hair, outline="")
                canvas.create_polygon(18, 18, 25, 13, 33, 17, 40, 13, 41, 23, fill=hair, outline="")
                canvas.create_oval(14, 13, 20, 19, fill="#FFB86B", outline="")
        else:
            canvas.create_oval(15, 8, 43, 42, fill=hair, outline="")
            canvas.create_oval(17, 13, 41, 42, fill=skin, outline="")
            if variant == 3:
                for x, y in ((18, 14), (23, 9), (29, 8), (35, 10), (40, 14)):
                    canvas.create_oval(x - 4, y - 4, x + 4, y + 4, fill=hair, outline="")
            elif variant == 4:
                canvas.create_arc(16, 6, 43, 28, start=0, extent=180, fill=hair, outline="")
                canvas.create_rectangle(16, 13, 20, 25, fill=hair, outline="")
            else:
                canvas.create_arc(15, 6, 44, 30, start=0, extent=180, fill=hair, outline="")
                canvas.create_polygon(18, 19, 24, 12, 31, 15, 39, 10, 42, 20, fill=hair, outline="")
        canvas.create_oval(22, 25, 24, 28, fill="#253047", outline="")
        canvas.create_oval(34, 25, 36, 28, fill="#253047", outline="")
        if variant == 1:
            canvas.create_oval(19, 22, 27, 30, outline="#26364A", width=1)
            canvas.create_oval(31, 22, 39, 30, outline="#26364A", width=1)
            canvas.create_line(27, 26, 31, 26, fill="#26364A", width=1)
        canvas.create_arc(25, 29, 33, 36, start=205, extent=130, style="arc", outline="#A65350", width=1)

    def _load_team_photo(self, slug):
        photo_dir = Path(__file__).resolve().parent / "assets" / "team"
        for suffix in (".png", ".jpg", ".jpeg"):
            path = photo_dir / f"{slug}{suffix}"
            if not path.exists():
                continue
            try:
                if Image is not None:
                    image = Image.open(path).convert("RGB")
                    image = ImageOps.fit(image, (116, 116), centering=(0.5, 0.38))
                    mask = Image.new("L", (116, 116), 0)
                    ImageDraw.Draw(mask).ellipse((1, 1, 115, 115), fill=255)
                    image.putalpha(mask)
                    resampling = getattr(Image, "Resampling", Image).LANCZOS
                    return ImageTk.PhotoImage(image.resize((58, 58), resampling))
                if path.suffix.lower() == ".png":
                    image = tk.PhotoImage(file=str(path))
                    scale = max(1, (max(image.width(), image.height()) + 57) // 58)
                    return image.subsample(scale, scale)
            except Exception:
                return None
        return None

    def _draw_round_rect(self, canvas, x1, y1, x2, y2, radius, **kwargs):
        pts = [x1 + radius, y1, x2 - radius, y1, x2, y1, x2, y1 + radius,
               x2, y2 - radius, x2, y2, x2 - radius, y2, x1 + radius, y2,
               x1, y2, x1, y2 - radius, x1, y1 + radius, x1, y1]
        return canvas.create_polygon(pts, smooth=True, splinesteps=24, **kwargs)

    def toggle_password(self):
        self.pass_entry.configure(show="" if self.remember_var.get() else "●")

    def login(self):
        username = self.user_entry.get().strip()
        password = self.pass_entry.get()
        if not username or not password:
            messagebox.showwarning(self.tr("Login", "تسجيل الدخول"),
                                   self.tr("Enter username and password.", "أدخل اسم الدخول وكلمة المرور."))
            return
        try:
            _cols, rows = self.call_proc("{CALL dbo.usp_Login (?,?)}", (username, password))
            if not rows:
                raise RuntimeError("Login returned no user information.")
            row = rows[0]
            self.username = row[0]
            self.role = row[1]
            self.clearance = int(row[2])
            self.student_id = row[3]
            self.dashboard()
        except Exception as exc:
            messagebox.showerror("Login failed", str(exc))

    # ------------------------------------------------------------- dashboard
    def dashboard(self):
        self.clear()
        rtl = self.lang == "ar"
        al = self.al()
        shell = tk.Frame(self.root, bg=PAL["bg"])
        shell.pack(fill="both", expand=True)

        # ---- sidebar
        side = tk.Frame(shell, bg=PAL["ink"], width=280)
        side.pack(side="right" if rtl else "left", fill="y")
        side.pack_propagate(False)

        brand = tk.Frame(side, bg=PAL["ink"])
        brand.pack(fill="x", padx=24, pady=(28, 0))
        tk.Label(brand, text="S", bg=PAL["primary"], fg="white", font=(FONT, 16, "bold"), width=2).pack(
            side="right" if rtl else "left")
        names = tk.Frame(brand, bg=PAL["ink"])
        names.pack(side="right" if rtl else "left", padx=12)
        tk.Label(names, text="SRMS", bg=PAL["ink"], fg="white", font=(FONT, 16, "bold")).pack(anchor=al)
        tk.Label(names, text=self.tr("ACADEMIC PORTAL", "البوابة الأكاديمية"), bg=PAL["ink"], fg="#8CA2C8",
                 font=(FONT, 7, "bold")).pack(anchor=al)

        profile = tk.Frame(side, bg=PAL["ink2"], highlightthickness=1, highlightbackground=PAL["ink3"])
        profile.pack(fill="x", padx=20, pady=(28, 0))
        av = tk.Canvas(profile, width=46, height=46, bg=PAL["ink2"], highlightthickness=0)
        av.create_oval(2, 2, 44, 44, fill=PAL["primary"], outline="")
        av.create_text(23, 23, text=(self.username or "?")[:1].upper(), fill="white", font=(FONT, 15, "bold"))
        av.pack(side="right" if rtl else "left", padx=14, pady=14)
        info = tk.Frame(profile, bg=PAL["ink2"])
        info.pack(side="right" if rtl else "left", pady=12)
        tk.Label(info, text=self.username, bg=PAL["ink2"], fg="white", font=(FONT, 11, "bold")).pack(anchor=al)
        arabic_role = {"Admin": "مدير النظام", "Instructor": "مدرّس", "TA": "مساعد تدريس", "Student": "طالب",
                       "Guest": "زائر"}.get(self.role, self.role)
        tk.Label(info, text=self.tr(self.role, arabic_role), bg=PAL["ink2"], fg=PAL["accent"],
                 font=(FONT, 9, "bold")).pack(anchor=al)

        tk.Label(side, text=self.tr("YOUR ACCESS", "صلاحياتك"), bg=PAL["ink"], fg="#7F94B8",
                 font=(FONT, 8, "bold")).pack(anchor=al, padx=26, pady=(30, 10))
        for item in self.access_summary():
            row = tk.Frame(side, bg=PAL["ink"])
            row.pack(fill="x", padx=26, pady=4)
            tk.Label(row, text="✓", bg=PAL["ink"], fg=PAL["accent"], font=(FONT, 9, "bold")).pack(
                side="right" if rtl else "left", anchor="n")
            tk.Label(row, text=item, bg=PAL["ink"], fg="#D2DDF0", font=(FONT, 9), wraplength=200,
                     justify="right" if rtl else "left").pack(side="right" if rtl else "left", padx=8)

        bottom = tk.Frame(side, bg=PAL["ink"])
        bottom.pack(side="bottom", fill="x", padx=20, pady=22)
        self.btn(bottom, self.tr("العربية", "English"), self.toggle_language, "dark").pack(fill="x", pady=(0, 8))
        self.btn(bottom, "⏻  " + self.tr("Sign out", "تسجيل الخروج"), self.logout, "danger").pack(fill="x")

        # ---- main area
        main = tk.Frame(shell, bg=PAL["bg"])
        main.pack(side="left", fill="both", expand=True, padx=36, pady=28)

        header = tk.Frame(main, bg=PAL["bg"])
        header.pack(fill="x")
        left = tk.Frame(header, bg=PAL["bg"])
        left.pack(side="right" if rtl else "left")
        tk.Label(left, text=self.tr(f"Good to see you, {self.username} 👋", f"أهلًا بك، {self.username} 👋"),
                 bg=PAL["bg"], fg=PAL["ink"], font=(FONT, 24, "bold")).pack(anchor=al)
        tk.Label(left, text=self.tr(f"{self.role} workspace  •  Choose an action to get started.",
                                    f"مساحة {arabic_role}  •  اختر إجراءً للبدء"),
                 bg=PAL["bg"], fg=PAL["muted"], font=(FONT, 10)).pack(anchor=al, pady=(4, 0))
        tk.Label(header, text="📅  " + date.today().strftime("%A, %d %B %Y"), bg=PAL["card"], fg=PAL["label"],
                 font=(FONT, 9, "bold"), padx=14, pady=8, highlightthickness=1,
                 highlightbackground=PAL["line"]).pack(side="left" if rtl else "right")

        if self.role == "Admin":
            notice = tk.Frame(main, bg="#FFF0E3", highlightthickness=1, highlightbackground="#FFD6B8")
            notice.pack(fill="x", pady=(14, 0))
            self._admin_notification_label = tk.Label(
                notice, text=self.tr("Checking role requests…", "جارٍ التحقق من طلبات الصلاحيات…"),
                bg="#FFF0E3", fg=PAL["ink"], font=(FONT, 10, "bold"))
            self._admin_notification_label.pack(side="right" if rtl else "left", padx=14, pady=10)
            HoverButton(notice, self.tr("View requests", "عرض الطلبات"), self.pending_requests,
                        bg=PAL["soft"], fg=PAL["primary"], hover=PAL["soft_h"], padx=14, pady=8).pack(
                            side="left" if rtl else "right", padx=10, pady=6)
            self._refresh_admin_notification()

        # stat strip
        stats = tk.Frame(main, bg=PAL["bg"])
        stats.pack(fill="x", pady=(22, 6))
        tiles = [
            ("🎭", self.tr("Role", "الدور"), self.tr(self.role, arabic_role), "blue"),
            ("🛡", self.tr("Clearance", "مستوى الصلاحية"),
             f"Level {self.clearance} · {self.classification_name(self.clearance)}" if self.lang == "en"
             else f"المستوى {self.clearance} · {self.classification_name(self.clearance)}", "violet"),
            ("🔐", self.tr("Session", "الجلسة"), self.tr("Secure", "آمنة"), "green"),
            ("🗄", self.tr("Database", "قاعدة البيانات"), self.tr("Connected", "متصلة") if self.conn
             else self.tr("Ready", "جاهزة"), "teal"),
        ]
        for i, (icon, label, value, tint) in enumerate(tiles):
            col = 3 - i if rtl else i
            t = tk.Frame(stats, bg=PAL["card"], highlightthickness=1, highlightbackground=PAL["line"])
            t.grid(row=0, column=col, sticky="nsew", padx=6 if 0 < i < 3 else (0, 6) if i == 0 and not rtl else 6)
            stats.grid_columnconfigure(col, weight=1, uniform="stat")
            bg, fg = TINTS[tint]
            tk.Label(t, text=icon, bg=bg, fg=fg, font=("Segoe UI Emoji", 14), width=3, pady=6).pack(
                side="right" if rtl else "left", padx=14, pady=14)
            box = tk.Frame(t, bg=PAL["card"])
            box.pack(side="right" if rtl else "left", pady=12)
            tk.Label(box, text=label.upper(), bg=PAL["card"], fg=PAL["muted"], font=(FONT, 8, "bold")).pack(anchor=al)
            tk.Label(box, text=value, bg=PAL["card"], fg=PAL["ink"], font=(FONT, 12, "bold")).pack(anchor=al)

        tk.Label(main, text=self.tr("Workspace", "مساحة العمل"), bg=PAL["bg"], fg=PAL["ink"],
                 font=(FONT, 15, "bold")).pack(anchor=al, pady=(18, 10))

        grid = tk.Frame(main, bg=PAL["bg"])
        grid.pack(fill="both", expand=True)
        cols = 3
        for c in range(cols):
            grid.grid_columnconfigure(c, weight=1, uniform="action")
        for idx, (icon, title, desc, command, tint) in enumerate(self.actions_for_role()):
            r, c = divmod(idx, cols)
            if rtl:
                c = cols - 1 - c
            self._action_card(grid, r, c, icon, title, desc, command, tint)

    def _action_card(self, grid, r, c, icon, title, desc, command, tint):
        al = self.al()
        rtl = self.lang == "ar"
        card = tk.Frame(grid, bg=PAL["card"], highlightthickness=1, highlightbackground=PAL["line"], cursor="hand2")
        card.grid(row=r, column=c, sticky="nsew", padx=6, pady=7)
        bg, fg = TINTS[tint]
        top = tk.Frame(card, bg=PAL["card"])
        top.pack(fill="x", padx=18, pady=(16, 6))
        tk.Label(top, text=icon, bg=bg, fg=fg, font=("Segoe UI Emoji", 15), width=3, pady=5).pack(
            side="right" if rtl else "left")
        arrow = tk.Label(top, text="←" if rtl else "→", bg=PAL["card"], fg="#B5BED2", font=(FONT, 14, "bold"))
        arrow.pack(side="left" if rtl else "right")
        tk.Label(card, text=title, bg=PAL["card"], fg=PAL["ink"], font=(FONT, 11, "bold"), anchor=al).pack(
            fill="x", padx=18)
        tk.Label(card, text=desc, bg=PAL["card"], fg=PAL["muted"], font=(FONT, 9), anchor=al,
                 justify="right" if rtl else "left", wraplength=250).pack(fill="x", padx=18, pady=(3, 16))

        def enter(_e):
            card.configure(highlightbackground=PAL["primary"], highlightthickness=2)
            arrow.configure(fg=PAL["primary"])

        def leave(_e):
            card.configure(highlightbackground=PAL["line"], highlightthickness=1)
            arrow.configure(fg="#B5BED2")

        def bind_tree(widget):
            widget.bind("<Enter>", enter, add="+")
            widget.bind("<Leave>", leave, add="+")
            widget.bind("<Button-1>", lambda _e: command(), add="+")
            widget.configure(cursor="hand2")
            for child in widget.winfo_children():
                bind_tree(child)

        bind_tree(card)

    def access_summary(self):
        access = {
            "Admin": ["Create accounts for every role", "Edit usernames, names, passwords and linked IDs",
                      "Manage users and roles", "Review role requests", "View grades and attendance",
                      "Course statistics"],
            "Instructor": ["Manage own profile", "View and enter grades", "View attendance", "Course statistics"],
            "TA": ["Manage own profile", "View assigned attendance", "Record attendance", "Request Instructor role", "View own role requests"],
            "Student": ["View own profile", "View published grades", "View own attendance", "Request TA role", "View own role requests"],
            "Guest": ["View public course information"],
        }.get(self.role, ["No permissions assigned"])
        if self.lang == "ar":
            t = {
                "Create accounts for every role": "إنشاء حسابات لكل الأدوار",
                "Edit usernames, names, passwords and linked IDs": "تعديل أسماء الدخول والأسماء وكلمات المرور والمعرّفات",
                "Manage users and roles": "إدارة المستخدمين والصلاحيات", "Review role requests": "مراجعة طلبات الصلاحيات",
                "View grades and attendance": "عرض الدرجات والحضور", "Course statistics": "إحصائيات المقررات",
                "Manage own profile": "إدارة الملف الشخصي", "View and enter grades": "عرض الدرجات وإدخالها",
                "View attendance": "عرض الحضور", "View assigned attendance": "عرض حضور المقررات المكلّف بها",
                "Record attendance": "تسجيل الحضور", "Request Instructor role": "طلب صلاحية مدرّس",
                "View own profile": "عرض الملف الشخصي", "View published grades": "عرض الدرجات المنشورة",
                "View own attendance": "عرض سجل الحضور", "Request TA role": "طلب صلاحية مساعد تدريس",
                "View own role requests": "عرض حالة طلبات الصلاحيات",
                "View public course information": "عرض معلومات المقررات العامة",
                "No permissions assigned": "لا توجد صلاحيات مخصصة",
            }
            return [t.get(i, i) for i in access]
        return access

    def actions_for_role(self):
        T = self.tr
        profile = ("👤", T("My profile", "ملفي الشخصي"), T("View your account details.", "عرض بيانات حسابك."),
                   self.get_profile, "blue")
        edit = ("✏️", T("Edit profile", "تعديل الملف الشخصي"),
                T("Update your contact and personal details.", "تحديث بيانات الاتصال والبيانات الشخصية."),
                self.edit_profile, "blue")
        options = {
            "Admin": [
                profile, edit,
                ("➕", T("Create account", "إنشاء حساب"),
                 T("Create an account for any project role.", "إنشاء حساب لأي دور في المشروع."),
                 self.create_user, "green"),
                ("👥", T("Manage users & roles", "إدارة المستخدمين والصلاحيات"),
                 T("Review accounts and assign approved roles.", "مراجعة الحسابات وتعيين الصلاحيات المعتمدة."),
                 self.manage_users, "violet"),
                ("📨", T("Role requests", "طلبات الصلاحيات"),
                 T("Approve or deny pending access requests.", "قبول أو رفض طلبات الوصول."),
                 self.pending_requests, "orange"),
                ("🎓", T("Grades", "الدرجات"), T("Review student grade records.", "مراجعة درجات الطلاب."),
                 self.get_grades, "teal"),
                ("🗓️", T("Attendance", "الحضور"), T("Review attendance records.", "مراجعة سجلات الحضور."),
                 self.get_attendance, "teal"),
                ("📊", T("Course statistics", "إحصائيات المقررات"),
                 T("View course averages when the minimum group size is met.",
                   "عرض متوسطات المقررات عند توفر الحد الأدنى للطلاب."),
                 self.course_average, "violet"),
            ],
            "Instructor": [
                profile, edit,
                ("🎓", T("View grades", "عرض الدرجات"), T("Review course grades.", "مراجعة درجات المقرر."),
                 self.get_grades, "teal"),
                ("📝", T("Enter grade", "إدخال درجة"),
                 T("Record or publish a student's grade.", "تسجيل درجة طالب أو نشرها."), self.add_grade, "green"),
                ("🗓️", T("Attendance", "الحضور"), T("Review attendance records.", "مراجعة سجلات الحضور."),
                 self.get_attendance, "teal"),
                ("📊", T("Course statistics", "إحصائيات المقررات"),
                 T("View eligible course averages.", "عرض متوسطات المقررات المتاحة."), self.course_average, "violet"),
            ],
            "TA": [
                profile, edit,
                ("🗓️", T("Assigned attendance", "حضور المقررات المكلّف بها"),
                 T("View attendance for assigned courses.", "عرض حضور المقررات المكلّف بها."),
                 self.get_attendance, "teal"),
                ("✅", T("Record attendance", "تسجيل الحضور"),
                 T("Mark attendance for an assigned course.", "تسجيل الحضور لمقرر مكلّف به."),
                 self.set_attendance, "green"),
                ("🚀", T("Request Instructor role", "طلب صلاحية مدرّس"),
                 T("Send a role upgrade request to an Admin.", "إرسال طلب ترقية الصلاحية للمدير."),
                 self.role_request, "orange"),
                ("📋", T("My role requests", "طلباتي"),
                 T("Check your request history and review status.", "اعرض طلباتك وحالتها."),
                 self.my_role_requests, "violet"),
            ],
            "Student": [
                ("👤", T("My profile", "ملفي الشخصي"), T("View your profile details.", "عرض بيانات ملفك."),
                 self.get_profile, "blue"),
                ("🎓", T("Published grades", "الدرجات المنشورة"),
                 T("View your grades released by an instructor.", "عرض الدرجات التي نشرها المدرّس."),
                 self.get_grades, "teal"),
                ("🗓️", T("My attendance", "حضوري"), T("View your attendance records.", "عرض سجل حضورك."),
                 self.get_attendance, "teal"),
                ("🚀", T("Request TA role", "طلب صلاحية مساعد تدريس"),
                 T("Send a role upgrade request to an Admin.", "إرسال طلب ترقية الصلاحية للمدير."),
                 self.role_request, "orange"),
                ("📋", T("My role requests", "طلباتي"),
                 T("Check your request history and review status.", "اعرض طلباتك وحالتها."),
                 self.my_role_requests, "violet"),
            ],
            "Guest": [("📚", T("Public courses", "المقررات العامة"),
                       T("Browse public course information.", "استعراض معلومات المقررات العامة."),
                       self.public_courses, "blue")],
        }
        return options.get(self.role, [])

    # ----------------------------------------------------------- read views
    def public_courses(self):
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_GetPublicCourses}")
            self.show_rows(self.tr("Public Courses", "المقررات العامة"), cols, rows, view="courses")
        except Exception as exc:
            messagebox.showerror("Error", str(exc))

    def get_profile(self):
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_GetOwnProfile (?)}", (self.username,))
            self.show_rows(self.tr("My Profile", "ملفي الشخصي"), cols, rows, view="profile")
        except Exception as exc:
            messagebox.showerror("Error", str(exc))

    def get_grades(self):
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_GetGrades (?)}", (self.username,))
            self.show_rows(self.tr("Grades", "الدرجات"), cols, rows, view="grades")
        except Exception as exc:
            messagebox.showerror("Access denied / Error", str(exc))

    def get_attendance(self):
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_GetAttendance (?)}", (self.username,))
            self.show_rows(self.tr("Attendance", "الحضور"), cols, rows, view="attendance")
        except Exception as exc:
            messagebox.showerror("Access denied / Error", str(exc))

    # --------------------------------------------------------------- dialogs
    def edit_profile(self):
        win, body = self.dialog(self.tr("Edit profile", "تعديل الملف الشخصي"),
                                self.tr("Only your own profile can be updated.", "يمكنك تعديل ملفك الشخصي فقط."))
        full = self.field(body, self.tr("Full name", "الاسم الكامل"))
        email = self.field(body, self.tr("Email", "البريد الإلكتروني"))
        phone = self.field(body, self.tr("Phone", "الهاتف"))
        dob = self.field(body, self.tr("Date of birth (YYYY-MM-DD)", "تاريخ الميلاد (YYYY-MM-DD)"))
        dept = self.field(body, self.tr("Department", "القسم"))

        def save():
            try:
                full_name = full.get().strip()
                if not full_name:
                    raise ValueError("Full Name is required.")
                dob_text = dob.get().strip() or None
                if dob_text:
                    date.fromisoformat(dob_text)  # validate before sending to SQL Server
                self.call_proc("{CALL dbo.usp_UpdateOwnProfile (?,?,?,?,?,?)}",
                               (self.username, full_name, email.get().strip() or None, phone.get().strip() or None,
                                dob_text, dept.get().strip() or None), fetch=False)
                messagebox.showinfo("Profile", "Your profile was updated successfully.", parent=win)
                win.destroy()
            except Exception as exc:
                messagebox.showerror("Profile", str(exc), parent=win)

        self.btn(body, self.tr("Save changes", "حفظ التغييرات"), save).pack(fill="x", pady=(22, 6))
        self.present(win)

    def manage_users(self):
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_AdminListUsers (?)}", (self.username,))
        except Exception as exc:
            messagebox.showerror("User Management", str(exc))
            return
        win = tk.Toplevel(self.root)
        win.title("Admin - Manage Users")
        win.configure(bg=PAL["bg"])
        band = tk.Frame(win, bg=PAL["ink"])
        band.pack(fill="x")
        tk.Label(band, text=self.tr("Manage users & roles", "إدارة المستخدمين والصلاحيات"), bg=PAL["ink"], fg="white",
                 font=(FONT, 16, "bold")).pack(anchor="w", padx=26, pady=(18, 2))
        tk.Label(band, text=self.tr("Select a row, then edit its account details.",
                                    "اختر صفًا ثم عدّل بيانات الحساب."),
                 bg=PAL["ink"], fg="#9FB3D6", font=(FONT, 9)).pack(anchor="w", padx=26, pady=(0, 16))
        tk.Frame(band, bg=PAL["accent"], height=3).pack(fill="x")
        body = tk.Frame(win, bg=PAL["bg"], padx=22, pady=18)
        body.pack(fill="both", expand=True)
        holder = tk.Frame(body, bg=PAL["bg"])
        holder.pack(fill="x")
        body._flash_holder = holder
        actions = tk.Frame(body, bg=PAL["bg"])
        actions.pack(side="bottom", fill="x", pady=(14, 0))
        tree = self.build_table(body, cols, rows)
        # Account, role and clearance records are Top Secret.
        users_level = self.view_level("users")
        self.mark_classified(body, users_level)

        def edit_selected():
            selected = tree.selection()
            if not selected:
                messagebox.showwarning("Edit account", "Select an account from the list first.", parent=win)
                return
            target = str(tree.item(selected[0], "values")[0])
            try:
                _c, details = self.call_proc("{CALL dbo.usp_AdminGetUserDetails (?,?)}", (self.username, target))
                if not details:
                    raise RuntimeError("The selected account was not found.")
                self.edit_account_dialog(details[0], win)
            except Exception as exc:
                messagebox.showerror("Edit account", str(exc), parent=win)

        def add_account():
            self.create_user(parent=win)

        def delete_selected():
            selected = tree.selection()
            if not selected:
                messagebox.showwarning(self.tr("Delete account", "حذف حساب"),
                                       self.tr("Select an account from the list first.", "اختر حسابًا من القائمة أولًا."), parent=win)
                return
            target = str(tree.item(selected[0], "values")[0])
            confirm = messagebox.askyesno(
                self.tr("Delete account", "حذف حساب"),
                self.tr(f"Permanently delete '{target}'? Its academic records will remain. You cannot delete your own account or the last active Admin.",
                        f"حذف حساب '{target}' نهائيًا؟ ستظل سجلاته الأكاديمية محفوظة. لا يمكن حذف حسابك الحالي أو آخر مدير نشط."),
                parent=win)
            if not confirm:
                return
            try:
                self.call_proc("{CALL dbo.usp_AdminDeleteUser (?,?)}",
                               (self.username, target), fetch=False)
                messagebox.showinfo(self.tr("Account deleted", "تم حذف الحساب"),
                                    self.tr(f"'{target}' was deleted.", f"تم حذف '{target}'."), parent=win)
                win.destroy()
                self.manage_users()
            except Exception as exc:
                messagebox.showerror(self.tr("Could not delete account", "تعذر حذف الحساب"), str(exc), parent=win)

        self.btn(actions, "✏️  " + self.tr("Edit selected", "تعديل المحدد"), edit_selected).pack(side="right")
        self.btn(actions, "🗑️  " + self.tr("Delete selected", "حذف المحدد"), delete_selected, "danger").pack(side="right", padx=8)
        self.btn(actions, "➕  " + self.tr("New account", "حساب جديد"), add_account, "soft").pack(side="right", padx=8)
        badge = self.tr("Classification", "التصنيف") + ": " + self.classification_name(users_level)
        tk.Label(actions, text="🔒  " + badge, bg=PAL["bad_soft"], fg=PAL["bad"], font=(FONT, 9, "bold"),
                 padx=10, pady=6).pack(side="left", padx=(0, 8))
        self.btn(actions, "⬇  " + self.tr("Export", "تصدير"),
                 lambda: self.export_rows(users_level, actions), "soft").pack(side="left")
        tree.bind("<Double-1>", lambda _e: edit_selected())
        self.present(win, size=self.fit_size(1000, 330 + min(max(len(rows), 1), 10) * 36), modal=False)

    def edit_account_dialog(self, account, parent):
        (target_username, full_name, current_role, _clearance, student_value,
         instructor_value, is_active) = account
        dialog, body = self.dialog(self.tr("Edit account", "تعديل الحساب"),
                                   self.tr(f"Editing '{target_username}'", f"تعديل الحساب '{target_username}'"), parent)
        holder = tk.Frame(body, bg=PAL["card"])
        holder.pack(fill="x")
        body._flash_holder = holder
        user = self.field(body, self.tr("Username", "اسم الدخول"), value=target_username or "")
        name = self.field(body, self.tr("Full name", "الاسم الكامل"), value=full_name or "")
        pwd = self.field(body, self.tr("New password", "كلمة مرور جديدة"), show="●")
        self.hint(body, self.tr("Leave password blank to keep the current one.",
                                "اترك كلمة المرور فارغة للاحتفاظ بالحالية."))
        role = self.combo(body, self.tr("Role", "الدور"), ["Admin", "Instructor", "TA", "Student", "Guest"], current_role)
        student_id = self.field(body, self.tr("Linked Student ID", "رقم الطالب المرتبط"),
                                value="" if student_value is None else str(student_value))
        instructor_id = self.field(body, self.tr("Linked Instructor ID", "رقم المدرّس المرتبط"),
                                   value="" if instructor_value is None else str(instructor_value))
        active_var = tk.BooleanVar(value=bool(is_active))
        ttk.Checkbutton(body, text=self.tr("Account is active", "الحساب مفعّل"), variable=active_var,
                        style="Card.TCheckbutton").pack(anchor=self.al(), pady=(14, 0))
        self.hint(body, self.tr("IDs must belong to existing Student or Instructor records.",
                                "يجب أن تنتمي المعرّفات إلى سجلات طالب أو مدرّس موجودة."))

        def update_id_fields(*_):
            student_id.configure(state="normal" if role.get() == "Student" else "disabled")
            instructor_id.configure(state="normal" if role.get() == "Instructor" else "disabled")

        role.bind("<<ComboboxSelected>>", update_id_fields)
        update_id_fields()

        def save():
            try:
                new_username = user.get().strip()
                new_full_name = name.get().strip()
                new_password = pwd.get() or None
                if not new_username or not new_full_name:
                    raise ValueError("Username and full name are required.")
                ls = (self.whole_number(student_id.get(), "Linked Student ID", "رقم الطالب المرتبط")
                      if role.get() == "Student" and student_id.get().strip() else None)
                li = (self.whole_number(instructor_id.get(), "Linked Instructor ID", "رقم المدرّس المرتبط")
                      if role.get() == "Instructor" and instructor_id.get().strip() else None)
                self.call_proc("{CALL dbo.usp_AdminUpdateAccount (?,?,?,?,?,?,?,?,?)}",
                               (self.username, target_username, new_username, new_full_name, new_password,
                                role.get(), ls, li, int(active_var.get())), fetch=False)
                if self.username == target_username:
                    self.username = new_username
                    self.role = role.get()
                    self.clearance = {"Admin": 2, "Instructor": 2, "TA": 2, "Student": 1, "Guest": 0}[self.role]
                messagebox.showinfo("Account updated", "The account details were updated successfully.", parent=dialog)
                dialog.destroy()
                parent.destroy()
                self.manage_users()
            except Exception as exc:
                messagebox.showerror("Could not update account", str(exc), parent=dialog)

        self.btn(body, self.tr("Save changes", "حفظ التغييرات"), save).pack(fill="x", pady=(20, 6))
        self.mark_classified(body, self.view_level("users"))
        self.present(dialog, parent)

    def create_user(self, parent=None):
        win, body = self.dialog(self.tr("Create account", "إنشاء حساب"),
                                self.tr("Only an active Admin can create accounts.",
                                        "الحسابات يُنشئها المدير النشط فقط."), parent)
        user = self.field(body, self.tr("Username", "اسم الدخول"))
        name = self.field(body, self.tr("Full name", "الاسم الكامل"))
        pwd = self.field(body, self.tr("Password", "كلمة المرور"), show="●")
        role = self.combo(body, self.tr("Account type", "نوع الحساب"),
                          ["Admin", "Instructor", "TA", "Student", "Guest"], "Student")
        student_id = self.field(body, self.tr("Student ID", "رقم الطالب"))
        instructor_id = self.field(body, self.tr("Instructor ID", "رقم المدرّس"))
        hint = self.hint(body, "")

        def update_student_field(*_):
            is_student = role.get() == "Student"
            is_instructor = role.get() == "Instructor"
            student_id.configure(state="normal" if is_student else "disabled")
            instructor_id.configure(state="normal" if is_instructor else "disabled")
            if is_student:
                message = self.tr("Enter an existing Student ID.", "أدخل رقم طالب موجود.")
            elif is_instructor:
                message = self.tr("Enter an existing Instructor ID.", "أدخل رقم مدرّس موجود.")
            else:
                message = self.tr("This account type does not need a linked ID.", "نوع الحساب ده لا يحتاج رقمًا مرتبطًا.")
            hint.configure(text=message)

        role.bind("<<ComboboxSelected>>", update_student_field)
        update_student_field()

        def save():
            try:
                username, full_name, password = user.get().strip(), name.get().strip(), pwd.get()
                if not username or not full_name or not password:
                    raise ValueError("Username, full name and password are required.")
                if len(password) < 8:
                    raise ValueError("Use a password with at least 8 characters.")
                linked = (self.whole_number(student_id.get(), "Student ID", "رقم الطالب")
                          if role.get() == "Student" and student_id.get().strip() else None)
                linked_instructor = (self.whole_number(instructor_id.get(), "Instructor ID", "رقم المدرّس")
                                     if role.get() == "Instructor" and instructor_id.get().strip() else None)
                if role.get() == "Student" and linked is None:
                    raise ValueError("Enter the existing Student ID for this account.")
                if role.get() == "Instructor" and linked_instructor is None:
                    raise ValueError("Enter the existing Instructor ID for this account.")
                self.call_proc("{CALL dbo.usp_AdminCreateUser (?,?,?,?,?,?,?)}",
                               (self.username, username, password, role.get(), linked, linked_instructor, full_name), fetch=False)
                messagebox.showinfo("Account created", f"The {role.get()} account '{username}' is ready.", parent=win)
                win.destroy()
                if parent is not None and parent.winfo_exists():
                    parent.destroy()
                self.manage_users()
            except Exception as exc:
                messagebox.showerror("Could not create account", str(exc), parent=win)

        self.btn(body, self.tr("Create account", "إنشاء الحساب"), save, "success").pack(fill="x", pady=(20, 6))
        self.present(win, parent=parent)

    def pending_requests(self):
        try:
            cols, rows = self.call_proc("{CALL dbo.usp_GetPendingRoleRequests (?)}", (self.username,))
        except Exception as exc:
            messagebox.showerror("Error", str(exc))
            return
        win = tk.Toplevel(self.root)
        win.title("Pending Role Requests")
        win.configure(bg=PAL["bg"])
        band = tk.Frame(win, bg=PAL["ink"])
        band.pack(fill="x")
        tk.Label(band, text=self.tr("Role requests", "طلبات الصلاحيات"), bg=PAL["ink"], fg="white",
                 font=(FONT, 16, "bold")).pack(anchor="w", padx=26, pady=(18, 2))
        tk.Label(band, text=self.tr("Select a request, then approve or deny it.", "اختر طلبًا ثم اقبله أو ارفضه."),
                 bg=PAL["ink"], fg="#9FB3D6", font=(FONT, 9)).pack(anchor="w", padx=26, pady=(0, 16))
        tk.Frame(band, bg=PAL["accent"], height=3).pack(fill="x")
        body = tk.Frame(win, bg=PAL["bg"], padx=22, pady=18)
        body.pack(fill="both", expand=True)
        controls = tk.Frame(body, bg=PAL["bg"])
        controls.pack(side="bottom", fill="x", pady=(14, 0))
        tree = self.build_table(body, cols, rows)

        tk.Label(controls, text=self.tr("Request ID", "رقم الطلب"), bg=PAL["bg"], fg=PAL["label"],
                 font=(FONT, 9, "bold")).pack(side="left")
        req = ttk.Entry(controls, width=10)
        req.pack(side="left", padx=8)

        def on_select(_e=None):
            sel = tree.selection()
            if sel:
                req.delete(0, "end")
                req.insert(0, str(tree.item(sel[0], "values")[0]))

        tree.bind("<<TreeviewSelect>>", on_select)

        def decide(choice):
            try:
                self.call_proc("{CALL dbo.usp_ReviewRoleRequest (?,?,?)}",
                               (self.username, self.whole_number(req.get(), "Request ID", "رقم الطلب"),
                                choice), fetch=False)
                done = "approved" if choice == "Approve" else "denied"
                messagebox.showinfo("Request", f"Request {done} successfully.", parent=win)
                win.destroy()
                self.pending_requests()
                self._refresh_admin_notification()
            except Exception as exc:
                messagebox.showerror("Error", str(exc), parent=win)

        self.btn(controls, "✕  " + self.tr("Deny", "رفض"), lambda: decide("Deny"), "danger").pack(side="right")
        self.btn(controls, "✓  " + self.tr("Approve", "قبول"), lambda: decide("Approve"), "success").pack(
            side="right", padx=8)
        self.present(win, size=(1000, 600), modal=False)

    def _refresh_admin_notification(self):
        label = getattr(self, "_admin_notification_label", None)
        if self.role != "Admin" or label is None or not label.winfo_exists():
            return
        pending = getattr(self, "_admin_poll_id", None)
        if pending is not None:
            try:
                self.root.after_cancel(pending)
            except tk.TclError:
                pass
            self._admin_poll_id = None
        try:
            _cols, requests = self.call_proc(
                "{CALL dbo.usp_GetPendingRoleRequests (?)}", (self.username,))
            count = len(requests)
            if count:
                label.configure(text=self.tr(
                    f"🔔 {count} role request(s) are waiting for your review.",
                    f"🔔 لديك {count} طلب/طلبات صلاحية في انتظار المراجعة."), fg="#A64B13")
            else:
                label.configure(text=self.tr("✓ No pending role requests.", "✓ لا توجد طلبات صلاحية معلّقة."),
                                 fg=PAL["ok"])
        except Exception:
            label.configure(text=self.tr("Role requests could not be loaded.", "تعذّر تحميل طلبات الصلاحيات."),
                             fg=PAL["bad"])
        self._admin_poll_id = self.root.after(15000, self._refresh_admin_notification)

    def my_role_requests(self):
        try:
            columns, rows = self.call_proc("{CALL dbo.usp_GetOwnRoleRequests (?)}", (self.username,))
            if not rows:
                messagebox.showinfo(self.tr("My role requests", "طلباتي"),
                                    self.tr("You have not submitted a role request yet.",
                                            "لم ترسل أي طلب صلاحية حتى الآن."))
                return
            self.show_rows(self.tr("My role requests", "طلباتي"), columns, rows, view="requests",
                           subtitle=self.tr("Your own request history and status.",
                                            "سجل طلباتك وحالتها فقط."))
        except Exception as exc:
            messagebox.showerror(self.tr("Role requests", "طلبات الصلاحيات"), str(exc))

    def role_request(self):
        target = "TA" if self.role == "Student" else "Instructor"
        win, body = self.dialog(self.tr("Request role upgrade", "طلب ترقية الصلاحية"),
                                self.tr("Your request will be sent to an Admin for review.",
                                        "سيصل طلبك إلى المدير للمراجعة."))
        requested = self.combo(body, self.tr("Requested role", "الدور المطلوب"), [target], target)
        tk.Label(body, text=self.tr("REASON (REQUIRED)", "السبب (مطلوب)"), bg=PAL["card"], fg=PAL["label"],
                 font=(FONT, 8, "bold"), anchor=self.al()).pack(fill="x", pady=(12, 5))
        reason = tk.Text(body, height=4, width=44, font=(FONT, 10), relief="flat", highlightthickness=1,
                         highlightbackground=PAL["line"], highlightcolor=PAL["primary"], padx=8, pady=6)
        reason.pack(fill="x")
        tk.Label(body, text=self.tr("COMMENTS (OPTIONAL)", "ملاحظات (اختياري)"), bg=PAL["card"], fg=PAL["label"],
                 font=(FONT, 8, "bold"), anchor=self.al()).pack(fill="x", pady=(12, 5))
        comments = tk.Text(body, height=3, width=44, font=(FONT, 10), relief="flat", highlightthickness=1,
                           highlightbackground=PAL["line"], highlightcolor=PAL["primary"], padx=8, pady=6)
        comments.pack(fill="x")

        def submit():
            try:
                why = reason.get("1.0", "end").strip()
                note = comments.get("1.0", "end").strip()
                chosen = requested.get().strip()
                if not chosen:
                    raise ValueError("Choose the requested role.")
                if not why:
                    raise ValueError("A reason is required.")
                self.call_proc("{CALL dbo.usp_SubmitRoleRequest (?,?,?,?)}",
                               (self.username, chosen, why, note or None))
                messagebox.showinfo("Request", "Your request has been submitted as Pending.", parent=win)
                win.destroy()
                self.my_role_requests()
            except Exception as exc:
                messagebox.showerror("Role Request", str(exc), parent=win)

        self.btn(body, self.tr("Submit request", "إرسال الطلب"), submit).pack(fill="x", pady=(20, 6))
        self.present(win)

    def add_grade(self):
        win, body = self.dialog(self.tr("Enter grade", "إدخال درجة"),
                                self.tr("Record a grade and optionally publish it to the student.",
                                        "سجّل الدرجة ويمكنك نشرها للطالب."))
        student = self.field(body, self.tr("Student ID", "رقم الطالب"))
        options = self.course_options()
        course = self.course_field(body, self.tr("Course ID", "رقم المقرر"), options)
        grade = self.field(body, self.tr("Grade (0-100)", "الدرجة (0-100)"))
        published = tk.BooleanVar(value=False)
        ttk.Checkbutton(body, text=self.tr("Publish grade to student", "نشر الدرجة للطالب"), variable=published,
                        style="Card.TCheckbutton").pack(anchor=self.al(), pady=(14, 0))

        def save():
            try:
                self.call_proc("{CALL dbo.usp_AddGrade (?,?,?,?,?)}",
                               (self.username,
                                self.whole_number(student.get(), "Student ID", "رقم الطالب"),
                                self.course_id(course.get(), options),
                                self.decimal_number(grade.get(), "Grade", "الدرجة"),
                                int(published.get())), fetch=False)
                messagebox.showinfo("Grade", "Grade saved successfully.", parent=win)
                win.destroy()
            except Exception as exc:
                messagebox.showerror("Error", str(exc), parent=win)

        self.btn(body, self.tr("Save grade", "حفظ الدرجة"), save, "success").pack(fill="x", pady=(20, 6))
        self.present(win)

    def set_attendance(self):
        win, body = self.dialog(self.tr("Record attendance", "تسجيل الحضور"),
                                self.tr("Mark attendance for an assigned course.", "سجّل الحضور لمقرر مكلّف به."))
        student = self.field(body, self.tr("Student ID", "رقم الطالب"))
        options = self.course_options()
        course = self.course_field(body, self.tr("Course ID", "رقم المقرر"), options)
        present = tk.BooleanVar(value=True)
        ttk.Checkbutton(body, text=self.tr("Present", "حاضر"), variable=present,
                        style="Card.TCheckbutton").pack(anchor=self.al(), pady=(14, 0))

        def save():
            try:
                self.call_proc("{CALL dbo.usp_SetAttendance (?,?,?,?)}",
                               (self.username,
                                self.whole_number(student.get(), "Student ID", "رقم الطالب"),
                                self.course_id(course.get(), options),
                                int(present.get())), fetch=False)
                messagebox.showinfo("Attendance", "Attendance saved successfully.", parent=win)
                win.destroy()
            except Exception as exc:
                messagebox.showerror("Error", str(exc), parent=win)

        self.btn(body, self.tr("Save attendance", "حفظ الحضور"), save, "success").pack(fill="x", pady=(20, 6))
        self.present(win)

    def course_average(self):
        win, body = self.dialog(self.tr("Course statistics", "إحصائيات المقرر"),
                                self.tr("Averages appear only when the minimum group size is met.",
                                        "تظهر المتوسطات عند توفر الحد الأدنى لعدد الطلاب."))
        options = self.course_options()
        course = self.course_field(body, self.tr("Course ID", "رقم المقرر"), options)
        self.hint(body, self.tr("Choose a course, or type its id or name.",
                                "اختر مقررًا، أو اكتب رقمه أو اسمه."))

        def run():
            try:
                chosen = self.course_id(course.get(), options)
                cols, rows = self.call_proc("{CALL dbo.usp_GetCourseAverage (?,?)}",
                                            (self.username, chosen))
                win.destroy()
                self.show_rows(self.tr("Course Statistics", "إحصائيات المقرر"), cols, rows,
                               view="statistics")
            except Exception as exc:
                messagebox.showerror(self.tr("Course Statistics", "إحصائيات المقرر"), str(exc), parent=win)

        course.bind("<Return>", lambda _e: run())
        self.btn(body, self.tr("Get average", "عرض المتوسط"), run).pack(fill="x", pady=(20, 6))
        self.present(win)
        course.focus_set()

    # ---------------------------------------------------------------- session
    def logout(self):
        self.username = self.role = self.clearance = self.student_id = None
        self.login_screen()

    def close(self):
        try:
            if self.conn is not None:
                self.conn.close()
        except Exception:
            pass
        self.root.destroy()


if __name__ == "__main__":
    root = tk.Tk()
    app = SRMSApp(root)
    root.protocol("WM_DELETE_WINDOW", app.close)
    root.mainloop()
