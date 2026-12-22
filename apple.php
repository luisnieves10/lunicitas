<?php
// LuniCitas — recibe los avisos del App Store (App Store Server Notifications, versión 2) y deja el plan
// de cada negocio igual que su suscripción de Apple: renovaciones, cancelaciones, vencimientos y reembolsos.
// En App Store Connect → la app → Información de la app → Notificaciones del servidor del App Store:
//   URL de producción y de sandbox: https://TU-DOMINIO/apple.php   (versión 2)
// Licencia AGPL-3.0
//
// No se confía en nada que no venga firmado por Apple: cada aviso es un JWS cuya cadena de certificados
// termina en la raíz de Apple (ver lc_apple_jws en lib.php).
require __DIR__ . '/lib.php';
header('Content-Type: application/json');

function fin($codigo, $msg) { http_response_code($codigo); echo json_encode(['ok' => $codigo < 300, 'msg' => $msg]); exit; }

if ($_SERVER['REQUEST_METHOD'] !== 'POST') fin(405, 'Solo POST');
$db = lc_conectar();
if (!$db) fin(503, 'No instalada');

$cuerpo = json_decode((string)file_get_contents('php://input', false, null, 0, 200000), true);
$aviso = lc_apple_jws($cuerpo['signedPayload'] ?? '');
if (!$aviso) fin(400, 'Firma no válida');
lc_meta_set($db, 'apple_ultimo_aviso', date('Y-m-d H:i:s') . ' ' . ($aviso['notificationType'] ?? '') . ' ' . ($aviso['subtype'] ?? ''));

$datos = $aviso['data'] ?? [];
if (($datos['bundleId'] ?? '') !== LC_APPLE_BUNDLE) fin(200, 'Otra app');
if (($aviso['notificationType'] ?? '') === 'TEST') fin(200, 'Prueba recibida');

$tx = lc_apple_jws($datos['signedTransactionInfo'] ?? '');
if (!$tx) fin(200, 'Sin transacción');
$renov = !empty($datos['signedRenewalInfo']) ? (lc_apple_jws($datos['signedRenewalInfo']) ?: []) : [];
[$ok, $msg] = lc_apple_aplicar($db, $tx, 0, $renov);
fin(200, $msg);
