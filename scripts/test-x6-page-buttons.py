#!/usr/bin/env python3
"""Run X6 page-key regressions against real product objects without starting the app.

Uses a separate linker entry point so this works with Command Line Tools even
when the XCTest/Swift Testing SDK modules are unavailable.
"""
import os
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parent.parent
env = {k: v for k, v in os.environ.items() if not k.startswith('SAYALL_')}
env['SAYALL_PRIVATE_PLATFORM_MODE'] = 'public'
command = ['xcrun', 'swift', 'build', '--disable-keychain', '--jobs', '2',
           '--scratch-path', str(root / '.build/x6-checks'), '-c', 'debug',
           '-Xswiftc', '-DX6_ADAPTER_PREVIEW', '--product', 'RemoteMic']
subprocess.run(command, cwd=root, env=env, check=True)
bin_dir = Path(subprocess.check_output(command + ['--show-bin-path'], cwd=root, env=env, text=True).strip())
executable = bin_dir / 'x6-page-checks'
subprocess.run([
    'xcrun', 'swiftc', '-parse-as-library', str(root / 'Tests/X6PageButtons/main.swift'),
    '-I', str(bin_dir / 'Modules'), '-I', str(bin_dir / 'AudioExceptionGuard.build'),
    '-I', str(bin_dir / 'AppleRemoteSupport.build'), '-F', str(bin_dir),
    '@' + str(bin_dir / 'RemoteMic.product/Objects.LinkFileList'),
    '-framework', 'Network', '-framework', 'IOKit',
    '-Xlinker', '-rpath', '-Xlinker', str(bin_dir),
    '-Xlinker', '-e', '-Xlinker', '_x6_page_checks', '-o', str(executable),
], cwd=root, check=True)
subprocess.run([str(executable)], cwd=root, check=True)
