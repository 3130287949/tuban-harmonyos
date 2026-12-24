#!/usr/bin/env python3
"""为「途伴」写入 HarmonyOS 签名配置并打包 signed HAP / APP。

前置条件：先在 DevEco Studio 中登录华为开发者账号，对 com.example.tuban 勾选
「Automatically generate signature」，生成 .cer / .p12 / .p7b 到 ~/.ohos/config。
也可通过参数显式传入三个文件路径与密码。

用法示例：
  python docs/tools/package_signed.py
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


def find_materials(args):
    cert = args.cert
    p12 = args.p12
    profile = args.profile
    if not (cert and p12 and profile):
        # 自动签名生成的文件名含包名/项目名，优先匹配 tuban；避免误用 ShikeAgent 旧证书
        cands = glob.glob(os.path.join(OHOS_CONFIG, '*[Tt]u[Bb]an*'))
        if not cands:
            print('未在 ~/.ohos/config 找到 com.example.tuban 的签名材料。')
            print('请先在 DevEco Studio 打开 TuBan → File > Project Structure > Signing Configs，')
            print('勾选 Automatically generate signature 完成自动签名，再用 --cert/--p12/--profile 传入路径。')
            sys.exit(2)
        base = os.path.commonprefix([os.path.basename(p) for p in cands]).rstrip('=.') if len(cands) > 1 else os.path.splitext(cands[0])[0]
        pool = glob.glob(os.path.join(OHOS_CONFIG, '*'))
        def pick(ext):
            hits = [p for p in pool if p.lower().endswith(ext) and 'tuban' in os.path.basename(p).lower()]
            if not hits:
                hits = [p for p in pool if p.lower().endswith(ext) and 'shike' not in os.path.basename(p).lower()]
            return hits[0] if hits else None
        cert = cert or pick('.cer')
        p12 = p12 or pick('.p12')
        profile = profile or pick('.p7b')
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
    print('>>>', ' '.join(cmd))
    out = subprocess.check_output(cmd, cwd=PROJECT, env=env, text=True, encoding='utf-8', errors='replace')
    print(out[-1500:])
    if 'Will skip sign' in out:
        print('签名未生效！请核对 signingConfigs 与证书/Profile 是否匹配 com.example.tuban。')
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
    pwd = args.store_password or os.environ.get('TUBAN_STORE_PASSWORD')
    alias = args.key_alias or os.environ.get('TUBAN_KEY_ALIAS')
    kpwd = args.key_password or os.environ.get('TUBAN_KEY_PASSWORD')
    if not (pwd and alias and kpwd):
        print('需要 --store-password / --key-alias / --key-password（或环境变量 TUBAN_*）。')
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
