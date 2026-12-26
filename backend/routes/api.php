<?php
/**
 * Central API route loader.
 * Keep module implementations in their own route files.
 * Add/remove module registrations here only through integration review.
 */

$moduleRouteFiles = [
    // Example: __DIR__ . '/modules/booking-inventory.php',
];

foreach ($moduleRouteFiles as $routeFile) {
    if (is_file($routeFile)) {
        require $routeFile;
    }
}
