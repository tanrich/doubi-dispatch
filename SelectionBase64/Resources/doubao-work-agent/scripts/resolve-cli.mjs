import { spawnSync } from 'node:child_process';
import { accessSync, constants, readFileSync, realpathSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, delimiter, isAbsolute, join } from 'node:path';

const platform = process.platform;
const executableName = platform === 'win32' ? 'doubao.exe' : 'doubao';
const requiredHelp = ['auth status', 'model list', '--export', '--output-format', 'stream-json', '--permission-mode'];

function standardInstall() {
  let dataRoot;
  if (platform === 'darwin') dataRoot = join(homedir(), 'Library', 'Application Support');
  if (platform === 'linux') {
    const xdg = process.env.XDG_DATA_HOME;
    dataRoot = xdg && isAbsolute(xdg) ? xdg : join(homedir(), '.local', 'share');
  }
  if (platform === 'win32') dataRoot = process.env.LOCALAPPDATA;
  return dataRoot && isAbsolute(dataRoot)
    ? join(dataRoot, 'doubao_cli', 'app', 'current', executableName)
    : null;
}

function recordedInstall() {
  try {
    return readFileSync(new URL('../local-cli-path.txt', import.meta.url), 'utf8').trim();
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

function officialPath(candidate) {
  if (!candidate || !isAbsolute(candidate)) return null;
  let resolved;
  try {
    resolved = realpathSync(candidate);
    if (basename(resolved) === 'doubao.mjs' || !statSync(resolved).isFile()) return null;
    accessSync(resolved, constants.X_OK);
  } catch {
    return null;
  }
  const probe = spawnSync(resolved, ['--help'], {
    encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 4_000, windowsHide: true,
  });
  const help = (probe.stdout ?? '') + '\n' + (probe.stderr ?? '');
  return probe.status === 0 && requiredHelp.every(option => help.includes(option)) ? resolved : null;
}

function resolveCli() {
  const override = process.env.DOUBAO_WORK_CLI_BIN?.trim();
  if (override) {
    const executable = officialPath(override);
    if (!executable) throw new Error('DOUBAO_WORK_CLI_BIN 须指向支持本技能命令的官方 CLI 绝对路径。');
    return executable;
  }
  const onPath = (process.env.PATH ?? '').split(delimiter).filter(isAbsolute)
    .map(directory => join(directory, executableName));
  for (const candidate of new Set([standardInstall(), recordedInstall(), ...onPath])) {
    const executable = officialPath(candidate);
    if (executable) return executable;
  }
  throw new Error('没有找到支持本技能命令的官方 @bytedance/doubao-cli。请检查已安装路径，或设置 DOUBAO_WORK_CLI_BIN。');
}

try {
  console.log(resolveCli());
} catch (error) {
  console.error('doubao-work-agent: ' + error.message);
  process.exitCode = 1;
}
