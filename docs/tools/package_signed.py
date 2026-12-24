#!/usr/bin/env python3
"""为「途伴」写入 HarmonyOS 签名配置并打包 signed HAP / APP。

本机已完成自动签名：证书材料在仓库根目录 key/（.p12 / TuBan.cer /
TuBanRelease.p7b），DevEco 生成的凭据缓存在 TuBan/.sign/sign-config.json5，
两者均在 .gitignore 中。脚本默认从这两个位置读取材料与凭据，可一键复现打包；
也可用参数显式传入三个文件路径与密码（换机或换证书时使用）。

用法示例：
  python docs/tools/package_signed.py                 # 用 key/ + .sign 缓存复现
  python docs/tools/package_signed.py --app           # 同时打包上架用 .app
  python docs/tools/package_signed.py --cert C:/.../tuban.cer --p12 C:/.../tuban.p12 \
      --profile C:/.../tuban.p7b --store-password **** --key-alias **** --key-password **** \
      --mode release --app
"""
import argparse
import glob
import json
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
PROJECT = os.path.join(ROOT, 'TuBan')
PROFILE_JSON5 = os.path.join(PROJECT, 'build-profile.json5')
SDK_HOME = r'D:/ProgramFiles/Code/Tool/DevEco Studio/sdk'
HVIGORW = r'D:/ProgramFiles/Code/Tool/DevEco Studio/tools/hvigor/bin/hvigorw'
OHOS_CONFIG = os.path.expanduser('~/.ohos/config')
KEY_DIR = os.path.join(ROOT, 'key')
SIGN_CACHE = os.path.join(PROJECT, '.sign', 'sign-config.json5')


def cached_credentials():
    """读取 DevEco 自动签名回填到 .sign/sign-config.json5 的凭据（本机专用）。"""
    if not os.path.isfile(SIGN_CACHE):
        return {}
    try:
        with open(SIGN_CACHE, 'r', encoding='utf-8') as f:
            cfg = json.load(f)
        material = cfg['signingConfigs'][0]['material']
        return {'store': material['storePassword'], 'alias': material['keyAlias'],
                'key': material['keyPassword']}
    except (ValueError, KeyError, IndexError) as e:
        print('签名缓存解析失败（将改用命令行参数）:', e)
        return {}


def find_materials(args):
    cert = args.cert
    p12 = args.p12
    profile = args.profile
    if not (cert and p12 and profile):
        # 本机自动签名材料统一放在 key/；兼容 DevEco 默认目录 ~/.ohos/config
        for base in [KEY_DIR, OHOS_CONFIG]:
            if not os.path.isdir(base):
                continue
            # os.listdir 而非 glob，避免漏掉 DevEco 生成的隐藏文件名 .p12
            pool = [os.path.join(base, n) for n in os.listdir(base)
                    if os.path.isfile(os.path.join(base, n))]
            def pick(ext):
                hits = [p for p in pool if p.lower().endswith(ext)
                        and 'tuban' in os.path.basename(p).lower()]
                if not hits:
                    hits = [p for p in pool if p.lower().endswith(ext)
                            and 'shike' not in os.path.basename(p).lower()]
                return hits[0] if hits else None
            cert = cert or pick('.cer')
            p12 = p12 or pick('.p12')
            profile = profile or pick('.p7b')
    if not (cert and p12 and profile):
        print('未找到 com.tuban.test 的签名材料（.cer / .p12 / .p7b）。')
        print('请先在 DevEco Studio 打开 TuBan → File > Project Structure > Signing Configs，')
        print('勾选 Automatically generate signature 完成自动签名，再用 --cert/--p12/--profile 传入路径。')
        sys.exit(2)
    for name, path in [('cert', cert), ('p12', p12), ('profile', profile)]:
        if not path or not os.path.isfile(path):
            print('缺少签名材料 %s: %s' % (name, path))
            sys.exit(2)
    return cert, p12, profile


def write_signing_config(cert, p12, profile, store_pwd, key_alias, key_pwd):
    with open(PROFILE_JSON5, 'r', encoding='utf-8') as f:
        cfg = json.load(f)
    app = cfg.setdefault('app', {})
    app['signingConfigs'] = [{
        'name': 'default',
        'type': 'HarmonyOS',
        'material': {
            'storePassword': store_pwd,
            'certpath': os.path.abspath(cert).replace('\\', '/'),
            'keyAlias': key_alias,
            'keyPassword': key_pwd,
            'profile': os.path.abspath(profile).replace('\\', '/'),
            'signAlg': 'SHA256withECDSA',
            'storeFile': os.path.abspath(p12).replace('\\', '/')
        }
    }]
    with open(PROFILE_JSON5, 'w', encoding='utf-8', newline='\n') as f:
        json.dump(cfg, f, ensure_ascii=False, indent=2)
        f.write('\n')
    print('已写入 signingConfigs:', PROFILE_JSON5)


def run_hvigor(args, mode, build_mode, task):
    env = os.environ.copy()
    env['DEVECO_SDK_HOME'] = SDK_HOME
    if os.name == 'nt':
        env['MSYS_NO_PATHCONV'] = '1'
    cmd = [HVIGORW, '--mode', mode, '-p', 'product=default', '-p', 'buildMode=' + build_mode, task, '--no-daemon']
    if os.name == 'nt':
        # hvigorw 是 bash 脚本，Windows 下需经 cmd 调 .bat，否则 CreateProcess 报 WinError 193
        cmd = ['cmd', '/c', HVIGORW + '.bat'] + cmd[1:]
    print('>>>', ' '.join(cmd))
    out = subprocess.check_output(cmd, cwd=PROJECT, env=env, text=True, encoding='utf-8', errors='replace')
    print(out[-1500:])
    if 'Will skip sign' in out:
        print('签名未生效！请核对 signingConfigs 与证书/Profile 是否匹配 com.tuban.test。')
        sys.exit(3)
    if 'BUILD SUCCESSFUL' not in out:
        print('构建失败。')
        sys.exit(4)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--cert')
    ap.add_argument('--p12')
    ap.add_argument('--profile')
    ap.add_argument('--store-password')
    ap.add_argument('--key-alias')
    ap.add_argument('--key-password')
    ap.add_argument('--mode', choices=['debug', 'release'], default='release')
    ap.add_argument('--app', action='store_true', help='同时打包上架用 .app')
    args = ap.parse_args()

    cert, p12, profile = find_materials(args)
    creds = cached_credentials()
    pwd = args.store_password or os.environ.get('TUBAN_STORE_PASSWORD') or creds.get('store')
    alias = args.key_alias or os.environ.get('TUBAN_KEY_ALIAS') or creds.get('alias')
    kpwd = args.key_password or os.environ.get('TUBAN_KEY_PASSWORD') or creds.get('key')
    if not (pwd and alias and kpwd):
        print('需要 --store-password / --key-alias / --key-password（或环境变量 TUBAN_*，'
              '或本机 TuBan/.sign/sign-config.json5 缓存）。')
        print('DevEco 自动签名生成的密码与别名见 IDE 回填的 build-profile.json5（可先勾选自动签名后查看）。')
        sys.exit(2)

    write_signing_config(cert, p12, profile, pwd, alias, kpwd)
    run_hvigor(args, 'module', args.mode, 'assembleHap')
    if args.app:
        run_hvigor(args, 'project', 'release', 'assembleApp')
    print('签名打包完成，产物：')
    for pattern in ['entry/build/default/outputs/default/*.hap', 'build/outputs/default/*.app']:
        for p in glob.glob(os.path.join(PROJECT, pattern)):
            if 'unsigned' not in os.path.basename(p):
                print('  ', p, os.path.getsize(p), 'bytes')


if __name__ == '__main__':
    main()
