"""Render the Windows installer for an already built FlClash bundle."""

import argparse
from pathlib import Path
import re
import subprocess


ARCHITECTURES = {'amd64': 'x64os', 'arm64': 'arm64'}


def render_script(template, version, source, output_name, root, arch):
    values = {
        'APP_ID': '728B3532-C74B-4870-9068-BE70FE12A3E6',
        'APP_VERSION': version,
        'APP_NAME': 'FlClash',
        'DISPLAY_NAME': 'FlClash',
        'PUBLISHER_NAME': 'ZhuoMneg',
        'PUBLISHER_URL': 'https://github.com/ZhuoMneg/FlClash',
        'INSTALL_DIR_NAME': r'{autopf64}\FlClash',
        'OUTPUT_BASE_FILENAME': output_name,
        'SETUP_ICON_FILE': str(root / 'windows/runner/resources/app_icon.ico'),
        'ARCH': ARCHITECTURES[arch],
        'EXECUTABLE_NAME': 'FlClash.exe',
        'SOURCE_DIR': str(source),
        'CHINESE_SIMPLIFIED_MESSAGES': str(
            root / 'windows/packaging/exe/ChineseSimplified.isl'
        ),
    }
    return re.sub(r'\{\{([A-Z_]+)\}\}', lambda match: values[match[1]], template)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('version')
    parser.add_argument('source')
    parser.add_argument('output')
    parser.add_argument('--compiler', required=True)
    parser.add_argument('--arch', choices=ARCHITECTURES, default='amd64')
    args = parser.parse_args()
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+', args.version):
        raise ValueError('Invalid installer version')
    root = Path(__file__).resolve().parents[1]
    source = Path(args.source).resolve(strict=True)
    for name in ('FlClash.exe', 'FlClashCore.exe', 'FlClashHelperService.exe',
                 'concord_tsnet.dll'):
        if not (source / name).is_file():
            raise ValueError(f'Missing application bundle file: {name}')
    output = Path(args.output).resolve()
    output.mkdir(parents=True, exist_ok=True)
    output_name = f'FlClash-{args.version}-windows-{args.arch}-setup'
    template = root / 'windows/packaging/exe/inno_setup.iss'
    script = render_script(template.read_text(encoding='utf-8'), args.version,
                           source, output_name, root, args.arch)
    script_path = output / 'FlClash.iss'
    script_path.write_text(script, encoding='utf-8-sig')
    subprocess.run([args.compiler, str(script_path)], cwd=output, check=True)
    package = output / f'{output_name}.exe'
    if not package.is_file() or package.stat().st_size == 0:
        raise ValueError('Missing installer output')


if __name__ == '__main__':
    main()
