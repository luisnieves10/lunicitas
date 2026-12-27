"""Crea en cada corrida un certificado Apple Distribution y un perfil App Store con la API de
App Store Connect, para firmar sin Mac ni iPhone registrado. No revoca certificados
anteriores salvo el más viejo cuando Apple llega al límite (revocar caduca los builds de TestFlight).
Uso: python3 firma.py <bundle_id> <nombre_perfil> <carpeta_salida>
Variables: KEY_ID, ISSUER, KEY_PATH. Escribe firma.p12, perfil.mobileprovision y clave.txt (contraseña del p12)."""
import base64, json, os, secrets, sys, time, urllib.parse, urllib.request, urllib.error
import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

API = "https://api.appstoreconnect.apple.com/v1"
REVOCAR = len(sys.argv) == 3 and sys.argv[1] == "--revocar"
if not REVOCAR:
    bundle, perfil_nombre, salida = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(salida, exist_ok=True)
llave = open(os.environ["KEY_PATH"]).read()

def token():
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ISSUER"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
                      llave, algorithm="ES256", headers={"kid": os.environ["KEY_ID"], "typ": "JWT"})

def api(metodo, ruta, cuerpo=None, tolera=False):
    req = urllib.request.Request(API + ruta, method=metodo, data=json.dumps(cuerpo).encode() if cuerpo else None,
                                 headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            t = r.read()
            return json.loads(t) if t else {}
    except urllib.error.HTTPError as e:
        texto = e.read().decode()[:800]
        if tolera:
            return {"error": e.code, "texto": texto}
        print("Error de Apple", metodo, ruta, e.code, texto); sys.exit(1)

if REVOCAR:
    # El certificado temporal solo firmó el archivo intermedio; la app subida la firma Apple en la nube.
    r = api("DELETE", "/certificates/" + sys.argv[2], tolera=True)
    print("Certificado temporal revocado", sys.argv[2], r.get("error", "ok")); sys.exit(0)

# 1. Ya no se revocan certificados en cada corrida: revocar uno hace que caduquen en TestFlight
#    todos los builds firmados con él (de esta app y de las otras apps de la cuenta).
#    Solo se revoca el más viejo cuando Apple dice que se llegó al límite de certificados.
def certificados():
    lista = api("GET", "/certificates?filter[certificateType]=DISTRIBUTION&limit=50")["data"]
    return sorted(lista, key=lambda c: c["attributes"].get("expirationDate") or "")

# 2. Llave nueva y solicitud de certificado
priv = rsa.generate_private_key(public_exponent=65537, key_size=2048)
csr = x509.CertificateSigningRequestBuilder().subject_name(x509.Name([
    x509.NameAttribute(NameOID.COMMON_NAME, "CI Luni"), x509.NameAttribute(NameOID.COUNTRY_NAME, "US")])).sign(priv, hashes.SHA256())
pem = csr.public_bytes(serialization.Encoding.PEM).decode()
cuerpo_cert = {"data": {"type": "certificates", "attributes": {"certificateType": "DISTRIBUTION", "csrContent": pem}}}
for intento in range(4):
    r = api("POST", "/certificates", cuerpo_cert, tolera=True)
    if "data" in r:
        cert = r["data"]; break
    actuales = certificados()
    if r["error"] != 409 or not actuales:
        print("Error de Apple al crear el certificado", r["error"], r["texto"]); sys.exit(1)
    viejo = actuales[0]
    api("DELETE", "/certificates/" + viejo["id"])
    print("Límite de certificados: revocado el más viejo", viejo["id"], viejo["attributes"].get("expirationDate"))
else:
    print("No se pudo crear el certificado"); sys.exit(1)
der = base64.b64decode(cert["attributes"]["certificateContent"])
print("Certificado creado", cert["id"])

# 3. Perfil App Store para el bundle
bid = api("GET", "/bundleIds?filter[identifier]=" + bundle)["data"]
bid = [b for b in bid if b["attributes"]["identifier"] == bundle][0]["id"]
for p in api("GET", "/profiles?filter[name]=" + urllib.parse.quote(perfil_nombre))["data"]:
    if p["attributes"]["name"] == perfil_nombre:
        api("DELETE", "/profiles/" + p["id"])
prof = api("POST", "/profiles", {"data": {"type": "profiles", "attributes": {"name": perfil_nombre, "profileType": "IOS_APP_STORE"},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bid}},
                          "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]}}}})["data"]
open(os.path.join(salida, "perfil.mobileprovision"), "wb").write(base64.b64decode(prof["attributes"]["profileContent"]))
print("Perfil creado", prof["attributes"]["uuid"])

# 4. Paquete p12 con contraseña aleatoria
clave = secrets.token_urlsafe(24)
enc = (serialization.PrivateFormat.PKCS12.encryption_builder().kdf_rounds(50000)
       .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC).hmac_hash(hashes.SHA1()).build(clave.encode()))
p12 = pkcs12.serialize_key_and_certificates(b"CI Luni", priv, x509.load_der_x509_certificate(der), None, enc)
open(os.path.join(salida, "firma.p12"), "wb").write(p12)
open(os.path.join(salida, "clave.txt"), "w").write(clave)
open(os.path.join(salida, "uuid.txt"), "w").write(prof["attributes"]["uuid"])
open(os.path.join(salida, "cert_id.txt"), "w").write(cert["id"])
