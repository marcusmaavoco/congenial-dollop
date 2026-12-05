<?php

/*
|--------------------------------------------------------------------------
| congenial-dollop: first-run bootstrap
|--------------------------------------------------------------------------
| Called by /etc/entrypoint.d/55-loops-init.sh on every start of the app
| container. Every step checks the database first, so it is safe to run
| any number of times:
|
|  1. Seed default admin settings, only when the table is empty (the
|     upstream seeder overwrites values, so it must never run twice).
|  2. Create the admin account from LOOPS_ADMIN_* env vars, only when
|     no user with that email or username exists yet.
|  3. Run upstream's boot-time checks (OAuth key perms, temp dirs).
|
| The admin password is passed in-process to the artisan command, so it
| never appears in a process list or shell history.
*/

use Illuminate\Contracts\Console\Kernel;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;

require __DIR__.'/../../vendor/autoload.php';
$app = require __DIR__.'/../../bootstrap/app.php';
$app->make(Kernel::class)->bootstrap();

function say(string $msg): void
{
    fwrite(STDOUT, "👉 loops-bootstrap: {$msg}\n");
}

function warn(string $msg): void
{
    fwrite(STDERR, "⚠️  loops-bootstrap: {$msg}\n");
}

function run(string $command, array $args = []): int
{
    $code = Artisan::call($command, $args + ['--no-interaction' => true]);
    $out = trim(Artisan::output());
    if ($out !== '') {
        fwrite($code === 0 ? STDOUT : STDERR, $out."\n");
    }

    return $code;
}

// 1. Default settings -------------------------------------------------------
if (DB::table('admin_settings')->count() === 0) {
    say('fresh database: seeding default admin settings');
    if (run('db:seed', ['--class' => 'AdminSettingsSeeder', '--force' => true]) !== 0) {
        warn('seeding admin settings failed');
        exit(1);
    }
}

// 2. Admin account from environment -----------------------------------------
$email = trim((string) env('LOOPS_ADMIN_EMAIL', ''));
$username = trim((string) env('LOOPS_ADMIN_USERNAME', ''));
$password = (string) env('LOOPS_ADMIN_PASSWORD', '');
$name = trim((string) env('LOOPS_ADMIN_NAME', '')) ?: ($username ?: 'Admin');

if ($email !== '' || $username !== '' || $password !== '') {
    if ($email === '' || $username === '' || $password === '') {
        warn('LOOPS_ADMIN_EMAIL, LOOPS_ADMIN_USERNAME and LOOPS_ADMIN_PASSWORD must all be set to create the admin account; skipping.');
    } else {
        $exists = DB::table('users')
            ->where('email', $email)
            ->orWhere('username', $username)
            ->exists();

        if ($exists) {
            say("admin account '{$username}' already exists, nothing to do.");
        } else {
            say("creating admin account '{$username}' <{$email}>");
            $code = run('create-admin-account', [
                '--name' => $name,
                '--username' => $username,
                '--email' => $email,
                '--password' => $password,
                '--force' => true,
            ]);
            if ($code !== 0) {
                // Do not stop the whole container over a bad username/password;
                // the message above says what to fix.
                warn('admin account was NOT created. Fix the LOOPS_ADMIN_* values in .env and restart the app container.');
            } else {
                if (env('LOOPS_ADMIN_PASSWORD_GENERATED')) {
                    say("admin account created. Log in with {$email} / {$password}");
                    say('(generated password, shown again with: docker compose exec app loops-secrets). Change it after logging in.');
                } else {
                    say('admin account created. You can now remove LOOPS_ADMIN_PASSWORD from .env.');
                }
            }
        }
    }
}

// 3. Upstream boot-time checks ----------------------------------------------
if (run('app:ensure-boottime') !== 0) {
    exit(1);
}
