"""GlassStore Pairing Helper for Windows.

One-time USB setup: finds the iPhone with idevice_id.exe, pairs with
idevice-tools.exe, then asks where to save the pairing file. Both tools
must sit next to this program.
"""
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import threading
import tkinter as tk
from tkinter import filedialog, ttk

UDID_PATTERN = re.compile(r'\b(?:[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40})\b')
NO_WINDOW = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
PAIR_TIMEOUT_SECONDS = 180


def tool_dir():
    if getattr(sys, 'frozen', False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.abspath(__file__))


def tool_path(name):
    exe = os.path.join(tool_dir(), name + '.exe')
    if not os.path.exists(exe):
        raise RuntimeError(f'Pairing tool is missing: {name}.exe. Keep it next to this program.')
    return exe


def run_tool(name, args):
    proc = subprocess.run([tool_path(name), *args], capture_output=True, text=True,
                          creationflags=NO_WINDOW, timeout=PAIR_TIMEOUT_SECONDS)
    text = (proc.stdout or '') + (proc.stderr or '')
    if proc.returncode != 0:
        raise RuntimeError(text.strip()[-1200:] or f'{name} failed')
    return text


def run_tool_live(name, args, log):
    """Run a tool, passing each line of its output to log() as it arrives."""
    proc = subprocess.Popen([tool_path(name), *args], stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True, bufsize=1,
                            creationflags=NO_WINDOW)
    lines = []

    def reader():
        for line in proc.stdout:
            line = line.rstrip()
            if line:
                lines.append(line)
                log(line)

    thread = threading.Thread(target=reader, daemon=True)
    thread.start()
    try:
        proc.wait(timeout=PAIR_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired:
        proc.kill()
        raise RuntimeError('Pairing timed out. Unlock the iPhone, tap Trust, and try again.')
    thread.join(timeout=5)
    text = '\n'.join(lines)
    if proc.returncode != 0:
        raise RuntimeError(text[-1200:] or f'{name} failed')
    return text


def find_devices():
    text = run_tool('idevice_id', [])
    return sorted(set(UDID_PATTERN.findall(text)))


def pair_to_temp(udid, log):
    """Pair the iPhone and return the path of a temporary pairing file."""
    directory = tempfile.mkdtemp()
    source = os.path.join(directory, 'pairing.plist')
    output = run_tool_live('idevice-tools', ['--udid', udid, 'rppairing', 'pair', 'GlassStore', source], log)
    if not os.path.exists(source):
        raise RuntimeError(output[-1200:] or 'Pairing did not create a file.')
    with open(source, 'rb') as handle:
        record = plistlib.load(handle)
    if not (isinstance(record.get('private_key'), bytes)
            and isinstance(record.get('public_key'), bytes)
            and isinstance(record.get('identifier'), str)):
        raise RuntimeError('The device did not return a remote pairing record.')
    record['DeviceUDID'] = udid
    with open(source, 'wb') as handle:
        plistlib.dump(record, handle, fmt=plistlib.FMT_XML)
    return source


class PairingHelper(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title('GlassStore Pairing Helper')
        self.geometry('540x440')
        self.resizable(False, False)
        self.busy = False
        self.selected = tk.StringVar()
        self.status = tk.StringVar(value='Connect your unlocked iPhone over USB and trust this PC.')
        self.build_ui()
        self.after(200, self.scan)

    def build_ui(self):
        pad = {'padx': 24}
        tk.Label(self, text='GlassStore Pairing Helper', font=('Segoe UI', 15, 'bold')).pack(anchor='w', pady=(20, 4), **pad)
        tk.Label(self, text='One-time USB setup. Keep the iPhone unlocked and tap Trust when it asks.',
                 wraplength=490, justify='left', fg='#555').pack(anchor='w', pady=(0, 14), **pad)
        self.combo = ttk.Combobox(self, textvariable=self.selected, state='readonly', width=60)
        self.combo.pack(anchor='w', **pad)
        self.combo.bind('<<ComboboxSelected>>', lambda _event: self.update_buttons())
        row = tk.Frame(self)
        row.pack(anchor='w', pady=14, **pad)
        self.find_button = ttk.Button(row, text='Find devices', command=self.scan)
        self.find_button.pack(side='left')
        self.create_button = ttk.Button(row, text='Pair and save', command=self.create, state='disabled')
        self.create_button.pack(side='left', padx=10)
        tk.Label(self, textvariable=self.status, wraplength=490, justify='left', font=('Segoe UI', 10)).pack(anchor='w', **pad)
        self.log_box = tk.Text(self, height=8, width=60, font=('Consolas', 9), state='disabled')
        self.log_box.pack(anchor='w', pady=(10, 0), **pad)
        tk.Label(self, text='The saved file contains private pairing credentials. Keep it private.',
                 wraplength=490, justify='left', fg='#555', font=('Segoe UI', 9)).pack(side='bottom', anchor='w', pady=14, **pad)

    def log(self, line):
        def add():
            self.log_box.configure(state='normal')
            self.log_box.insert('end', line + '\n')
            self.log_box.see('end')
            self.log_box.configure(state='disabled')
        self.after(0, add)

    def set_busy(self, busy):
        self.busy = busy
        self.find_button.state(['disabled'] if busy else ['!disabled'])
        self.update_buttons()

    def update_buttons(self):
        enabled = not self.busy and bool(self.selected.get())
        self.create_button.state(['!disabled'] if enabled else ['disabled'])

    def run_in_background(self, work, on_done):
        def target():
            try:
                result = work()
                self.after(0, lambda: on_done(result, None))
            except Exception as error:
                self.after(0, lambda: on_done(None, error))
        self.set_busy(True)
        threading.Thread(target=target, daemon=True).start()

    def scan(self):
        def done(devices, error):
            self.set_busy(False)
            if error:
                self.status.set(str(error))
                return
            self.combo['values'] = devices
            self.selected.set(devices[0] if len(devices) == 1 else '')
            self.status.set('No device found. Unlock your iPhone, connect USB and tap Trust.'
                            if not devices else 'Choose your iPhone, then press Pair and save.')
            self.update_buttons()
        self.run_in_background(find_devices, done)

    def create(self):
        udid = self.selected.get()
        self.status.set('Pairing. Unlock your iPhone and tap Trust if it asks. This can take a minute.')
        self.log_box.configure(state='normal')
        self.log_box.delete('1.0', 'end')
        self.log_box.configure(state='disabled')

        def done(temp_path, error):
            self.set_busy(False)
            if error:
                self.status.set(str(error))
                return
            destination = filedialog.asksaveasfilename(
                title='Save private pairing file', initialfile='GlassStore-remote-pairing.plist',
                defaultextension='.plist', filetypes=[('Property list', '*.plist'), ('All files', '*.*')])
            if not destination:
                self.status.set('Paired, but nothing was saved. Press Pair and save again to save the file.')
                return
            try:
                with open(temp_path, 'rb') as source, open(destination, 'wb') as target:
                    target.write(source.read())
                self.status.set(f'Saved to {destination}. Copy this file to your iPhone and import it in GlassStore → Pairing file.')
            except OSError as error:
                self.status.set(f'Could not save the file: {error}')

        self.run_in_background(lambda: pair_to_temp(udid, self.log), done)


if __name__ == '__main__':
    PairingHelper().mainloop()
