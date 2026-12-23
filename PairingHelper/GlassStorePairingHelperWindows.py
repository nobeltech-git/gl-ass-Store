"""GlassStore Pairing Helper for Windows.

One-time USB setup: finds the iPhone with idevice_id.exe and creates a
remote pairing file with idevice-tools.exe. Both tools must sit next to
this program.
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
import uuid

UDID_PATTERN = re.compile(r'\b(?:[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40})\b')
NO_WINDOW = getattr(subprocess, 'CREATE_NO_WINDOW', 0)


def tool_dir():
    if getattr(sys, 'frozen', False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.abspath(__file__))


def run_tool(name, args):
    exe = os.path.join(tool_dir(), name + '.exe')
    if not os.path.exists(exe):
        raise RuntimeError(f'Pairing tool is missing: {name}.exe')
    proc = subprocess.run([exe, *args], capture_output=True, text=True,
                          creationflags=NO_WINDOW)
    text = (proc.stdout or '') + (proc.stderr or '')
    if proc.returncode != 0:
        raise RuntimeError(text[-1200:] or f'{name} failed')
    return text


def find_devices():
    text = run_tool('idevice_id', [])
    return sorted(set(UDID_PATTERN.findall(text)))


def create_pairing(udid, destination):
    directory = tempfile.mkdtemp()
    try:
        source = os.path.join(directory, 'pairing.plist')
        output = run_tool('idevice-tools', ['--udid', udid, 'rppairing', 'pair', 'GlassStore', source])
        if not os.path.exists(source):
            raise RuntimeError(output[-1200:] or 'Pairing did not create a file.')
        with open(source, 'rb') as handle:
            record = plistlib.load(handle)
        if not (isinstance(record.get('private_key'), bytes)
                and isinstance(record.get('public_key'), bytes)
                and isinstance(record.get('identifier'), str)):
            raise RuntimeError('The device did not return a remote pairing record.')
        record['DeviceUDID'] = udid
        with open(destination, 'wb') as handle:
            plistlib.dump(record, handle, fmt=plistlib.FMT_XML)
    finally:
        for name in os.listdir(directory):
            try:
                os.remove(os.path.join(directory, name))
            except OSError:
                pass
        try:
            os.rmdir(directory)
        except OSError:
            pass


class PairingHelper(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title('GlassStore Pairing Helper')
        self.geometry('520x410')
        self.resizable(False, False)
        self.devices = []
        self.busy = False
        self.selected = tk.StringVar()
        self.status = tk.StringVar(value='Connect your unlocked iPhone over USB and trust this PC.')
        self.build_ui()
        self.after(200, self.scan)

    def build_ui(self):
        pad = {'padx': 24}
        tk.Label(self, text='GlassStore Pairing Helper', font=('Segoe UI', 15, 'bold')).pack(anchor='w', pady=(20, 4), **pad)
        tk.Label(self, text='One-time USB setup. Signing, installation and refresh run on your iPhone afterwards using your local VPN.',
                 wraplength=470, justify='left', fg='#555').pack(anchor='w', pady=(0, 14), **pad)
        self.combo = ttk.Combobox(self, textvariable=self.selected, state='readonly', width=56)
        self.combo.pack(anchor='w', **pad)
        row = tk.Frame(self)
        row.pack(anchor='w', pady=14, **pad)
        self.find_button = ttk.Button(row, text='Find devices', command=self.scan)
        self.find_button.pack(side='left')
        self.create_button = ttk.Button(row, text='Create pairing file', command=self.create, state='disabled')
        self.create_button.pack(side='left', padx=10)
        tk.Label(self, textvariable=self.status, wraplength=470, justify='left', font=('Segoe UI', 10)).pack(anchor='w', **pad)
        tk.Label(self, text='The exported file contains private pairing credentials. Keep it private. This helper does not request your Apple ID password.',
                 wraplength=470, justify='left', fg='#555', font=('Segoe UI', 9)).pack(side='bottom', anchor='w', pady=18, **pad)
        self.combo.bind('<<ComboboxSelected>>', lambda _event: self.update_buttons())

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
            except Exception as error:  # shown to the user
                self.after(0, lambda: on_done(None, error))
        self.set_busy(True)
        threading.Thread(target=target, daemon=True).start()

    def scan(self):
        def done(devices, error):
            self.set_busy(False)
            if error:
                self.status.set(str(error))
                return
            self.devices = devices
            self.combo['values'] = devices
            self.selected.set(devices[0] if len(devices) == 1 else '')
            self.status.set('No device found. Unlock your iPhone, connect USB and accept Trust on both devices.'
                            if not devices else 'Choose your iPhone, then create its pairing file.')
            self.update_buttons()
        self.run_in_background(find_devices, done)

    def create(self):
        udid = self.selected.get()
        destination = filedialog.asksaveasfilename(
            title='Save private pairing file', initialfile='GlassStore-remote-pairing.plist',
            defaultextension='.plist', filetypes=[('Property list', '*.plist'), ('All files', '*.*')])
        if not destination:
            return
        self.status.set('Pairing over USB. Keep your iPhone unlocked and accept any trust prompt.')

        def done(_result, error):
            self.set_busy(False)
            if error:
                self.status.set(str(error))
            else:
                self.status.set('Saved. Copy this file to your iPhone and import it in GlassStore → On-device installation → Pairing file. You can close this helper afterwards.')
        self.run_in_background(lambda: create_pairing(udid, destination), done)


if __name__ == '__main__':
    PairingHelper().mainloop()
