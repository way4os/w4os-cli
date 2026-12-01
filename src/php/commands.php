<?php

declare(strict_types=1);

namespace OpenSimCli;

use W4OS\Engine\Archives\ArchiveRunner;
use W4OS\Engine\Archives\BackupService;
use W4OS\Engine\Archives\DatabaseDump;
use W4OS\Engine\Archives\OarBackup;
use W4OS\Engine\Archives\Rotation;
use W4OS\Engine\Config\GridConfig;
use W4OS\Engine\Console\InstanceConsoleService;
use W4OS\Engine\Data\Connections;
use W4OS\Engine\Models\Avatar;
use W4OS\Engine\Models\Estate;
use W4OS\Engine\Models\Grid;
use W4OS\Engine\Network\Ports;
use W4OS\Engine\Provisioning\DatabaseService;
use W4OS\Engine\Provisioning\GridOptions;
use W4OS\Engine\Provisioning\GridRegistry;
use W4OS\Engine\Provisioning\LocationFinder;
use W4OS\Engine\Provisioning\NullUi;
use W4OS\Engine\Provisioning\Places;
use W4OS\Engine\Provisioning\Slug;
use W4OS\Engine\Provisioning\Web\HelpersConfig;
use W4OS\Engine\Provisioning\Web\Services;
use W4OS\Engine\Provisioning\Web\SitePages;
use W4OS\Engine\Provisioning\Web\Snippets;
use W4OS\Engine\Runtime\Environment;

/** The local commands that use the engine's services and models. */
final class Commands
{
    /**
     * The archives of regions (OAR), the files of the caller: pack a folder, tell what an archive holds, check it, unpack it.
     *
     * @param list<string> $args pack DIR [FILE] | info FILE | check FILE | unpack FILE [DIR]
     */
    public static function oar(array $args): int
    {
        [$action, $source, $target] = array_pad(array_values($args), 3, null);
        if (!in_array($action, ['pack', 'info', 'check', 'unpack'], true) || $source === null) {
            fwrite(STDERR, "usage: opensim oar pack DIR [FILE]\n       opensim oar info FILE\n       opensim oar check FILE\n       opensim oar unpack FILE [DIR]\n");

            return 2;
        }
        try {
            switch ($action) {
                case 'pack':
                    $dir = rtrim($source, '/');
                    $target ??= preg_replace('/-src$/', '', $dir) . '.oar';
                    \W4OS\Engine\Archives\Oar::pack($dir, $target);
                    echo "$target\n";

                    return 0;
                case 'info':
                    foreach (\W4OS\Engine\Archives\Oar::info($source) as $key => $value) {
                        printf("%-16s %s\n", $key, is_array($value) ? implode('x', $value) : (is_bool($value) ? ($value ? 'yes' : 'no') : (string) ($value ?? '')));
                    }

                    return 0;
                case 'check':
                    $problems = \W4OS\Engine\Archives\Oar::check($source);
                    echo $problems === [] ? "ok\n" : implode("\n", $problems) . "\n";

                    return $problems === [] ? 0 : 1;
                default:
                    $target ??= preg_replace('/\.oar$/', '', $source) . '-src';
                    \W4OS\Engine\Archives\Oar::unpack($source, $target);
                    echo "$target\n";

                    return 0;
            }
        } catch (\RuntimeException $error) {
            fwrite(STDERR, 'opensim: error: ' . $error->getMessage() . "\n");

            return 1;
        }
    }

    /** @param list<string> $args */
    public static function toggle(string $verb, Environment $environment, array $args): int
    {
        if ($args === []) {
            fwrite(STDERR, "usage: opensim $verb INSTANCE...\n       opensim $verb GRID search|economy|profiles|offline|ossl-extended|map-warp3d [VARIANT] [URL]\n");

            return 2;
        }
        $grids = Grid::all($environment)->items();
        // A grid by its nick; with a feature after it, by its name too as a person writes it
        $grid = Grid::find($environment, $args[0]) ?? (isset($args[1]) ? Grid::called($environment, $args[0]) : null);
        if ($grid !== null && isset($args[1]) && ($option = (new GridOptions($grid))->resolve($args[1])) !== null) {
            $more = array_slice($args, 2);
            $variant = isset($more[0]) && !str_contains($more[0], '/') ? strtolower(array_shift($more)) : '';
            $options = new GridOptions($grid);
            $option = $options->resolve($args[1], $variant);
            if ($option === null || count($more) > 1) {
                fwrite(STDERR, "usage: opensim $verb GRID search|economy|profiles|offline|ossl-extended|map-warp3d [VARIANT] [URL]\n");

                return 2;
            }
            $result = $verb === 'enable'
                ? $options->enable($option->name(), $more === [] ? [] : ['prefix' => $more[0]])
                : $options->disable($option->name());
            if ($result['error'] !== null) {
                fwrite(STDERR, "$verb: {$result['error']}\n");

                return 1;
            }
            $state = $verb . 'd';
            fwrite(STDOUT, "{$option->name()} $state for {$grid->nick()}\n");
            foreach ($result['notes'] as $note) {
                fwrite(STDOUT, "note: $note\n");
            }

            return 0;
        }

        $instances = [];
        foreach ($grids as $candidate) {
            if ($candidate->robustIni() !== null) {
                $entry = ['type' => 'grid', 'model' => $candidate];
                $instances[$candidate->nick()] = $entry;
                $instances[Slug::snake($candidate->nick())] = $entry;
            }
            foreach ($candidate->simulators() as $simulator) {
                $entry = ['type' => 'simulator', 'model' => $simulator];
                $name = basename($simulator->ini(), '.ini');
                $instances[$name] = $entry;
                $instances[Slug::snake($name)] = $entry;
            }
        }
        $enable = $verb === 'enable';
        $failed = false;
        foreach ($args as $name) {
            $key = Slug::snake($name);
            if (!isset($instances[$key])) {
                fwrite(STDERR, "$verb: no grid or simulator called $name\n");
                $failed = true;
                continue;
            }
            $entry = $instances[$key];
            $model = $entry['model'];
            if ($model->isEnabled() === $enable) {
                fwrite(STDOUT, "{$entry['type']} $name is already {$verb}d\n");
                continue;
            }
            if ($enable ? $model->enable() : (function () use ($model): bool { $model->disable(); return !$model->isEnabled(); })()) {
                fwrite(STDOUT, "{$entry['type']} $name {$verb}d" . ($enable ? ": opensim start $name" : '') . "\n");
            } else {
                fwrite(STDERR, "$verb: could not update $name\n");
                $failed = true;
            }
        }

        return $failed ? 1 : 0;
    }

    /**
     * The keys of the engine API (opensim api-key create LABEL | list | revoke LABEL|ID): made, listed and revoked by the user of the
     * instances, whose state folder keeps them; a key is shown once, when it is made.
     *
     * @param list<string> $args
     */
    public static function apiKey(Environment $environment, array $args): int
    {
        $keys = \W4OS\Engine\Security\ApiKeys::for($environment);
        $action = $args[0] ?? '';
        $what = trim(implode(' ', array_slice($args, 1)));
        if ($action === 'create' && $what !== '') {
            $made = $keys->create($what);
            fwrite(STDOUT, "{$made['key']}\n");
            fwrite(STDERR, "api-key: key {$made['id']} ($what) made; it is shown once, keep it now\n");

            return 0;
        }
        if ($action === 'list') {
            foreach ($keys->all() as $key) {
                printf(
                    "%-10s %-30s %s%s\n",
                    $key['id'],
                    $key['label'],
                    date('Y-m-d H:i', (int) $key['created']),
                    $key['revoked'] !== null ? '  revoked ' . date('Y-m-d H:i', (int) $key['revoked']) : '',
                );
            }

            return 0;
        }
        if ($action === 'revoke' && $what !== '') {
            if (!$keys->revoke($what)) {
                return self::error('api-key', "no key to revoke called $what.\nopensim api-key list");
            }
            fwrite(STDOUT, "$what revoked\n");

            return 0;
        }

        return self::error('api-key', "usage: opensim api-key create LABEL\n       opensim api-key list\n       opensim api-key revoke LABEL|ID", 2);
    }

    /** @param list<string> $args */
    public static function web(Environment $environment, array $args): int
    {
        $options = ['grid' => '', 'docroot' => '', 'socket' => '', 'port' => '', 'web-group' => '', 'prefix' => '', 'outside' => ''];
        $words = [];
        for ($i = 0; $i < count($args); $i++) {
            if (preg_match('/^--(grid|docroot|socket|port|web-group|prefix|outside)(?:=(.*))?$/', $args[$i], $m)) {
                if (isset($m[2])) {
                    $options[$m[1]] = $m[2];
                } elseif (isset($args[$i + 1])) {
                    $options[$m[1]] = $args[++$i];
                } else {
                    return self::error('web', "--{$m[1]} needs a value", 2);
                }
            } else {
                $words[] = $args[$i];
            }
        }
        $actions = ['show', 'snippet', 'paths', 'check', 'set', 'api'];
        $action = 'show';
        if ($words !== [] && !in_array($words[0], $actions, true)) {
            $options['grid'] = $options['grid'] ?: array_shift($words);
        }
        if ($words !== []) {
            $action = array_shift($words);
            if (!in_array($action, $actions, true)) {
                return self::error('web', "unknown action $action", 2);
            }
        }
        $grids = [];
        foreach (Grid::all($environment)->items() as $grid) {
            if ($grid->robustIni() !== null) {
                $grids[$grid->nick()] = $grid;
            }
        }
        if ($options['grid'] === '' && count($grids) === 1) {
            $options['grid'] = (string) array_key_first($grids);
        }
        // By its nick, or by its name as a person writes it
        $grid = $grids[$options['grid']] ?? ($options['grid'] === '' ? null : ($grids[(string) Grid::called($environment, $options['grid'])?->nick()] ?? null));
        if ($grid === null) {
            return self::error('web', $grids === [] ? 'no local grid' : 'select a grid: ' . implode(', ', array_keys($grids)), 2);
        }
        if ($action === 'set') {
            if (count($words) !== 2) {
                return self::error('web', 'usage: opensim web [GRID] set ' . implode('|', [SitePages::HELPERS, ...array_keys(SitePages::PAGES)]) . ' URL', 2);
            }
            try {
                $set = SitePages::set($grid, $words[0], $words[1]);
            } catch (\InvalidArgumentException $e) {
                return self::error('web', $e->getMessage(), 2);
            }
            printf("%s: %s\n  %s in %s\n", $set['page'], $set['url'], implode(', ', $set['keys']), $set['file']);
            if ($set['restart'] !== null) {
                fwrite(STDOUT, "The viewers are told once {$set['restart']} restarts.\nopensim restart {$grid->nick()}\n");
            }
            return 0;
        }
        // The engine API for the sites of this machine, run as the user of the instances: its pool, then what the web server needs
        if ($action === 'api') {
            $user = $environment->layout->systemUser() ?: (string) (posix_getpwuid(posix_geteuid())['name'] ?? 'opensim');
            $socket = $options['socket'] !== '' ? $options['socket'] : Snippets::API_SOCKET;
            // The port of the grid (the one a web server serves already, else one of its block, kept with the grid)
            $port = $options['port'] !== '' ? (int) $options['port'] : $grid->apiPort();
            $group = $options['web-group'] !== '' ? $options['web-group'] : (($words[0] ?? '') === 'caddy' ? 'caddy' : 'www-data');
            try {
                $snippet = Snippets::api($words[0] ?? '', $grid->nick(), $options['docroot'], $socket, $port);
            } catch (\InvalidArgumentException $e) {
                return self::error('web', $e->getMessage() . "\nopensim web [GRID] api caddy|nginx|apache [--socket PATH] [--port N] [--web-group GROUP]", 2);
            }
            fwrite(STDOUT, Snippets::pool($user, $group, $socket) . "\n" . $snippet);
            fwrite(STDOUT, "\nThen a key for the site, and in the site: engine remote, api_url http://127.0.0.1:$port/api, that key.\nopensim api-key create SITE\n");

            return 0;
        }
        // The addresses of the helpers outside a prefix (the mini site under it), for a block of their own: one per line
        if ($action === 'paths') {
            if ($options['outside'] === '') {
                return self::error('web', 'usage: opensim web [GRID] paths --outside /PREFIX', 2);
            }
            foreach (Snippets::outside($grid, $options['outside']) as $path) {
                fwrite(STDOUT, "$path\n");
            }

            return 0;
        }
        $directory = $grid->directory();
        $services = HelpersConfig::services($directory);
        $webUrl = HelpersConfig::webUrl($directory);
        if ($action === 'snippet') {
            try {
                fwrite(STDOUT, Snippets::render(
                    $words[0] ?? '',
                    $grid->nick(),
                    $directory,
                    $options['docroot'],
                    $options['socket'],
                    $webUrl,
                    // Under the path of a block of its own (the mini site under /opensim): the helpers under it alone
                    $options['prefix'],
                    // The addresses it names on its site wherever they are (the paths of an install of before)
                    $grid,
                ));
                return 0;
            } catch (\InvalidArgumentException $e) {
                return self::error('web', $e->getMessage(), 2);
            }
        }
        $rows = [];
        foreach (array_keys(Services::SCRIPTS) as $service) {
            $rows[$service] = [$services->url($webUrl, $service), Services::SCRIPTS[$service]];
        }
        // The pages for people: the address of each, who serves it (the helpers under their base, the site elsewhere)
        $pages = SitePages::rows($grid);
        foreach ($pages as $page) {
            $page['url'] === null || ($rows[$page['page']] = [(string) preg_replace('#/?\[AGENT_NAME\].*$#', '', $page['url']), "@{$page['page']}"]);
        }
        if ($action === 'check') {
            $failed = false;
            foreach ($rows as $service => [$url]) {
                $headers = @get_headers($url, false, stream_context_create(['http' => ['timeout' => 5, 'ignore_errors' => true]]));
                $status = $headers === false ? 'no answer' : (string) ($headers[0] ?? '?');
                $ok = $headers !== false && !preg_match('# (404|403|50[234]) #', $status);
                $failed = $failed || !$ok;
                printf("%-15s %-50s %s\n", $service, $url, $ok ? "ok ($status)" : "FAILED ($status)");
            }
            return $failed ? 1 : 0;
        }
        printf("Grid:      %s\nWeb URL:   %s\nHelpers:   %s\n", $grid->nick(), $webUrl !== '' ? $webUrl : '(none)', $grid->helpersUrl() ?? $services->base());
        foreach (array_keys(Services::SCRIPTS) as $service) {
            printf("  %-15s %s\n", $service, $rows[$service][0]);
        }
        fwrite(STDOUT, "\nPages (the helpers serve what is under their base, the site the rest: opensim web {$grid->nick()} set PAGE URL):\n");
        foreach ($pages as $page) {
            printf("  %-15s %-55s %s (%s)\n", $page['page'], $page['url'] ?? '(none)', $page['servedBy'] ?? '-', $page['source'] ?? '-');
        }
        fwrite(STDOUT, "\nThe web server needs its snippet, and the paths of the helpers outside a prefix.\nopensim web {$grid->nick()} snippet <caddy|nginx|apache> [--prefix /PATH]\nopensim web {$grid->nick()} paths --outside /PATH\n");
        return 0;
    }

    /** @param list<string> $args */
    public static function next(Environment $environment, array $args): int
    {
        $what = array_shift($args) ?? '';
        $gridFirst = null;
        if (!in_array($what, ['port', 'location'], true) && ($args[0] ?? '') === 'location') {
            $gridFirst = $what;
            array_shift($args);
            $what = 'location';
        }
        if (!in_array($what, ['port', 'location'], true)) {
            return self::error('next', "usage: opensim next port [MIN] [COUNT] [-e PORT]\n       opensim next GRID location [X,Y] [COUNT] [-e X,Y]", 2);
        }
        $exclude = [];
        $words = $gridFirst === null ? [] : [$gridFirst];
        while ($args !== []) {
            $arg = array_shift($args);
            if ($arg === '-e' || $arg === '--exclude') {
                if ($args === []) return self::error('next', "$arg needs a value", 2);
                $exclude[] = array_shift($args);
            } else {
                $words[] = $arg;
            }
        }
        $number = static fn(?string $value, int $default): int => $value === null ? $default : (ctype_digit($value) ? (int) $value : -1);
        if ($what === 'port') {
            $min = $number($words[0] ?? null, 9010);
            $count = $number($words[1] ?? null, 1);
            if ($min < 1 || $count < 1 || count($words) > 2 || array_filter($exclude, static fn(string $e): bool => !ctype_digit($e)) !== []) {
                return self::error('next', 'MIN, COUNT and excluded ports must be positive numbers', 2);
            }
            $known = (new GridRegistry(new DatabaseService(new NullUi())))->knownPorts($environment);
            fwrite(STDOUT, implode("\n", (new Ports($environment))->nextFree($min, $count, [...array_map('intval', $exclude), ...$known])) . "\n");
            return 0;
        }
        $nick = $words[0] ?? '';
        $wish = isset($words[1]) ? LocationFinder::parse($words[1]) : [];
        $count = $number($words[2] ?? null, 1);
        if ($nick === '' || $wish === null || $count < 1 || count($words) > 3) {
            return self::error('next', 'usage: opensim next GRID location [X,Y] [COUNT] [-e X,Y]', 2);
        }
        $grid = Grid::called($environment, $nick);
        if ($grid === null) return self::error('next', "no grid named '$nick'");
        $known = (new GridRegistry(new DatabaseService(new NullUi())))->locations($grid);
        foreach ($exclude as $place) {
            if (($taken = LocationFinder::parse($place)) === null) return self::error('next', "'$place' is not a place, use x,y", 2);
            LocationFinder::take($known, $taken[0], $taken[1]);
        }
        $wish = $wish ?: $grid->centerPlace();
        $unreachable = false;
        for ($i = 0; $i < $count; $i++) {
            [$x, $y] = Places::nearestFree($grid, $known, $wish[0], $wish[1], null, $unreachable);
            fwrite(STDOUT, "$x,$y\n");
            LocationFinder::take($known, $x, $y);
        }
        if ($unreachable) {
            fwrite(STDERR, "next: the grid does not answer at {$grid->baseHostname()}:{$grid->privatePort()}, its regions are not all known here\n");
        }
        return 0;
    }

    /** @param list<string> $args */
    public static function ban(Environment $environment, array $args): int
    {
        $output = getcwd() ?: '.';
        $words = [];
        for ($i = 0; $i < count($args); $i++) {
            if (preg_match('/^--output(?:=(.*))?$/', $args[$i], $m)) {
                $output = $m[1] ?? ($args[++$i] ?? '');
            } else {
                $words[] = $args[$i];
            }
        }
        $grids = array_values(array_filter(Grid::all($environment)->items(), static fn(Grid $grid): bool => !$grid->isRemote()));
        $nicks = array_map(static fn(Grid $grid): string => $grid->nick(), $grids);
        $grid = null;
        // Its first word a grid of this machine, by its nick or by its name: else the words are the avatars
        $named = $words === [] || preg_match('/^[0-9a-f-]{36}$/i', $words[0]) === 1 ? null : Grid::called($environment, $words[0])?->nick();
        if ($named !== null && in_array($named, $nicks, true)) {
            array_shift($words);
            $grid = $grids[array_search($named, $nicks, true)];
        } elseif (count($grids) === 1) {
            $grid = $grids[0];
        }
        if ($grid === null) {
            return self::error('ban', $grids === [] ? 'no local grid' : 'several grids here: ' . implode(', ', $nicks) . ".\nopensim ban GRID AVATAR...", 2);
        }
        if ($words === [] || $output === '') {
            return self::error('ban', 'usage: opensim ban [GRID] AVATAR... [--output DIR]', 2);
        }
        if (!is_dir($output) || !is_writable($output)) {
            return self::error('ban', "cannot write in $output");
        }
        $config = GridConfig::fromFolder($grid->directory());
        if (Connections::key($config, 'UserAccountService') === null) {
            return self::error('ban', "no account database in {$grid->nick()} Robust config");
        }
        if (Connections::pdo($config, 'UserAccountService') === null) {
            return self::error('ban', 'cannot read account database: ' . (Connections::reason($config, 'UserAccountService') ?? '?'));
        }

        $plan = BanPlan::make($config, $words);
        foreach ($plan->problems as $problem) {
            fwrite(STDERR, "ban: $problem\n");
        }
        if ($plan->users === []) {
            return 1;
        }
        $files = [];
        foreach ($plan->files(date('Y-m-d H:i:s')) as $suffix => $text) {
            $files[$suffix] = rtrim($output, '/') . "/ban.$suffix";
            if (file_put_contents($files[$suffix], $text) === false) {
                return self::error('ban', "cannot write {$files[$suffix]}");
            }
        }
        foreach ($plan->users as $user) {
            fwrite(STDOUT, "{$user->uuid()}\t{$user->label()}\n");
        }
        fwrite(STDOUT, sprintf("%d delete and %d ban statements in %s and %s (users: %s; hypergrid data: %s)\n", $plan->deletes(), $plan->bans(), $files['cleanup'], $files['ban'], $files['users'], $files['hg_traveling_data']));
        if ($plan->deletes() + $plan->bans() > 0) {
            fwrite(STDOUT, "The databases are unchanged. Back them up, stop the simulators, review the files, then run:\n    cat {$files['cleanup']} {$files['ban']} | mysql\n");
        }
        return 0;
    }

    /** @param list<string> $args */
    public static function archives(string $verb, Environment $environment, array $args): int
    {
        if ($args === []) return self::error($verb, "usage: opensim $verb iar|oar ...", 2);
        [$code, $file] = ArchiveRunner::system($environment)->run($verb, $args);
        if ($file !== null) fwrite(STDOUT, "$file\n");
        return $code;
    }

    /** @param list<string> $args */
    public static function backup(Environment $environment, array $args): int
    {
        $refs = [];
        $options = [];
        while ($args !== []) {
            $arg = array_shift($args);
            if ($arg === '--logs' || $arg === '--archives' || $arg === '--oars') {
                $options[substr($arg, 2)] = true;
            } elseif (preg_match('/^--simulator(?:=(.*))?$/', $arg, $m)) {
                $value = $m[1] ?? (array_shift($args) ?? '');
                if ($value === '') return self::error('backup', '--simulator needs the config of a simulator of another install', 2);
                $options['simulator'] = $value;
            } elseif (preg_match('/^--(output|keep)(?:=(.*))?$/', $arg, $m)) {
                $value = $m[2] ?? (array_shift($args) ?? '');
                if ($value === '') return self::error('backup', "--{$m[1]} needs a value", 2);
                if ($m[1] === 'output' && !str_starts_with($value, '/')) $value = getcwd() . '/' . $value;
                if ($m[1] === 'keep') {
                    try { $value = Rotation::count($value); } catch (\InvalidArgumentException $e) { return self::error('backup', $e->getMessage(), 2); }
                }
                $options[$m[1]] = $value;
            } elseif (str_starts_with($arg, '-') && $arg !== '_') {
                return self::error('backup', "unknown option $arg", 2);
            } else {
                $refs[] = $arg;
            }
        }
        if (isset($options['oars'])) {
            return self::backupOars($environment, $refs, $options);
        }
        // A simulator of another install, as it is (its databases, its files): the backup an import makes first
        if (isset($options['simulator'])) {
            $file = (string) (realpath($options['simulator']) ?: $options['simulator']);
            if (!is_readable($file)) return self::error('backup', "cannot read $file", 2);
            try {
                $raw = \W4OS\Engine\Config\ConfigReader::load($file, [], false, true);
                $backup = \W4OS\Engine\Archives\SourceBackup::prepare(
                    $environment,
                    $file,
                    $refs[0] ?? 'source',
                    \W4OS\Engine\Provisioning\Import\SimulatorImporter::name($raw, $file),
                    \W4OS\Engine\Provisioning\Import\SimulatorImporter::regionFiles($raw, $file),
                );
                fwrite(STDOUT, $backup->write() . "\n");
                return 0;
            } catch (\InvalidArgumentException|\RuntimeException $e) {
                return self::error('backup', $e->getMessage());
            }
        }
        try {
            $files = (new BackupService($environment, DatabaseDump::write(...), static fn(string $message) => fwrite(STDERR, "$message\n")))->run($refs, $options);
            fwrite(STDOUT, implode("\n", $files) . "\n");
            return 0;
        } catch (\InvalidArgumentException|\RuntimeException $e) {
            return self::error('backup', $e->getMessage());
        }
    }

    /**
     * The OAR of every region of the simulators that run, in the backup root.
     *
     * @param list<string> $refs
     * @param array<string,mixed> $options
     */
    private static function backupOars(Environment $environment, array $refs, array $options): int
    {
        $say = static fn(string $message) => fwrite(STDERR, "$message\n");
        $runner = ArchiveRunner::system($environment, 900);
        try {
            $result = (new OarBackup(
                $environment,
                static fn(array $arguments): array => $runner->run('save', $arguments),
                static fn(string $ini): bool => InstanceConsoleService::running($ini),
                $say,
            ))->run($refs, array_intersect_key($options, ['output' => 1, 'keep' => 1]));
        } catch (\InvalidArgumentException|\RuntimeException $e) {
            return self::error('backup', $e->getMessage());
        }
        fwrite(STDOUT, implode("\n", $result['saved']) . ($result['saved'] === [] ? '' : "\n"));
        $say(sprintf('%d saved, %d simulator(s) skipped, %d failed', count($result['saved']), $result['skipped'], $result['failed']));

        return $result['failed'] > 0 ? 1 : 0;
    }

    /** @param list<string> $args */
    public static function rest(array $args, ?Environment $engine = null): int
    {
        // opensim rest INSTANCE [--wait SECONDS] (-- COMMAND | -): the remote console of an instance, at the address and with the
        // account of its config; with -, the lines of the standard input in one session, each a command or the answer to a question
        if ($engine !== null && isset($args[0]) && !str_starts_with($args[0], '-')) {
            $name = (string) array_shift($args);
            $wait = \W4OS\Engine\Console\RestConsole::WAIT;
            if (($args[0] ?? '') === '--wait') {
                $wait = (float) ($args[1] ?? 0);
                $args = array_slice($args, 2);
            }
            if (($args[0] ?? '') === '-') {
                $lines = [];
                while (($read = fgets(STDIN)) !== false) {
                    $lines[] = rtrim($read, "\r\n");
                }
            } else {
                $line = implode(' ', ($args[0] ?? '') === '--' ? array_slice($args, 1) : $args);
                $lines = $line === '' ? [] : [$line];
            }
            $instance = \W4OS\Engine\OpenSim::instance($engine, $name);
            if ($instance === null || $lines === [] || $wait <= 0) {
                return self::error('rest', $instance === null ? "no instance called $name" : 'usage: opensim rest INSTANCE [--wait SECONDS] (-- COMMAND | -)');
            }
            $console = $instance->console();
            if (!$console instanceof \W4OS\Engine\Console\RestConsole) {
                return self::error('rest', "$name has no remote console.\nopensim console $name");
            }
            $lines = $console->lines($lines, $wait);
            if ($lines === null) {
                return self::error('rest', "$name does not answer on its remote console.\nopensim status");
            }
            foreach ($lines as $text) {
                echo \W4OS\Engine\Text\Secrets::mask((string) $text), "\n";
            }

            return 0;
        }
        $script = dirname(__DIR__, 2) . '/vendor/way4os/opensim-rest-php/opensim-rest-cli.php';
        if (!is_file($script)) return self::error('rest', 'opensim-rest-php is not installed');
        $process = proc_open([PHP_BINARY, $script, ...$args], [0 => STDIN, 1 => STDOUT, 2 => STDERR], $pipes);
        return is_resource($process) ? proc_close($process) : 1;
    }

    private static function error(string $command, string $message, int $code = 1): int
    {
        fwrite(STDERR, "$command: $message\n");
        return $code;
    }
}
