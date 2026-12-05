<?php

/*
|--------------------------------------------------------------------------
| congenial-dollop: filesystems override
|--------------------------------------------------------------------------
|
| Loops reads and writes all media (videos, thumbnails, avatars) through the
| disk named "s3". This wrapper loads upstream's config unchanged and only
| re-points that disk based on LOOPS_STORAGE_DRIVER:
|
|   LOOPS_STORAGE_DRIVER=local  (default) files go to storage/app/public and
|                               are served from APP_URL/storage
|   LOOPS_STORAGE_DRIVER=s3     upstream's real S3 disk, configured by AWS_*
|
| Because upstream's file is loaded as-is, new disks or options added by
| future Loops releases keep working without changes here.
|
*/

$config = require __DIR__.'/../docker/config/filesystems.upstream.php';

if (strtolower((string) env('LOOPS_STORAGE_DRIVER', 'local')) !== 's3') {
    $config['disks']['s3'] = [
        'driver' => 'local',
        'root' => storage_path('app/public'),
        'url' => rtrim((string) env('APP_URL'), '/').'/storage',
        'visibility' => 'public',
        'throw' => false,
        'report' => false,
    ];
}

return $config;
