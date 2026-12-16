#!/bin/bash

# Pastikan .env ada di folder yang sama
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ ! -f ".env" ] && [ -f "${SCRIPT_DIR}/.env" ]; then
   cd "${SCRIPT_DIR}" || exit 1
fi

if [ ! -f ".env" ]; then
   echo "File .env tidak ditemukan!"
   exit 1
fi

set -a
source .env
set +a

if [ -z "${BASE_URL}" ] || [ -z "${TOKEN}" ] || [ -z "${ID_PEGAWAI}" ]; then
   echo "Konfigurasi .env tidak lengkap (BASE_URL/TOKEN/ID_PEGAWAI kosong)!"
   exit 1
fi

# Set current date tanggal mm-dd-yyyy & yyyy-mm-dd hh:mm:ss
tanggal=$(date +"%m-%d-%Y")
waktu=$(date +"%Y-%m-%d %H:%M:%S")
fileTimestamp=$(date +"%Y%m%d_%H%M%S")

# Helper validasi koordinat "lat,lon"
is_valid_coord() {
   local val="$1"
   local lat="${val%%,*}"
   local lon="${val#*,}"
   if [ -z "$val" ] || [ "$lat" = "$val" ]; then
      return 1
   fi
   if ! [[ "$lat" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || ! [[ "$lon" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; then
      return 1
   fi
   awk -v la="$lat" -v lo="$lon" 'BEGIN { exit !(la >= -90 && la <= 90 && lo >= -180 && lo <= 180 && !(la == 0 && lo == 0)) }'
}

# Helper ambil koordinat via CoreLocation macOS (memerlukan izin Location Services)
get_corelocation_coord() {
   if command -v CoreLocationCLI >/dev/null 2>&1; then
      local cliCoord
      cliCoord=$(CoreLocationCLI -once -format "%latitude,%longitude" 2>/dev/null | tr -d ' \t\r\n')
      if is_valid_coord "$cliCoord"; then
         echo "$cliCoord"
         return 0
      fi
   fi

   if [ "$(uname -s)" != "Darwin" ] || ! command -v clang >/dev/null 2>&1; then
      return 1
   fi

   local cacheDir="${HOME}/Library/Caches/clockout-location"
   if ! mkdir -p "$cacheDir" 2>/dev/null; then
      cacheDir="/tmp/clockout-location"
      mkdir -p "$cacheDir" 2>/dev/null || return 1
   fi

   local locApp="${cacheDir}/ClockoutLocation.app"
   local locBin="${locApp}/Contents/MacOS/ClockoutLocation"
   local locPlist="${locApp}/Contents/Info.plist"

   if [ ! -x "$locBin" ] || [ ! -f "$locPlist" ]; then
      mkdir -p "${locApp}/Contents/MacOS" 2>/dev/null || return 1
      cat <<'PLIST' > "$locPlist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>id.local.clockout.location</string>
    <key>CFBundleName</key>
    <string>ClockoutLocation</string>
    <key>CFBundleExecutable</key>
    <string>ClockoutLocation</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>Digunakan untuk mengambil koordinat lokasi saat clock out.</string>
    <key>NSLocationUsageDescription</key>
    <string>Digunakan untuk mengambil koordinat lokasi saat clock out.</string>
</dict>
</plist>
PLIST
      if ! clang -x objective-c -fobjc-arc -framework Foundation -framework CoreLocation -o "$locBin" - 2>/dev/null <<'OBJC'
#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>

@interface LocDelegate : NSObject <CLLocationManagerDelegate>
@property (strong, nonatomic) CLLocationManager *manager;
@end

@implementation LocDelegate
- (instancetype)init {
    self = [super init];
    if (self) {
        if (![CLLocationManager locationServicesEnabled]) {
            exit(2);
        }
        _manager = [[CLLocationManager alloc] init];
        _manager.delegate = self;
        _manager.desiredAccuracy = kCLLocationAccuracyBest;
        CLAuthorizationStatus st = _manager.authorizationStatus;
        if (st == kCLAuthorizationStatusDenied || st == kCLAuthorizationStatusRestricted) {
            exit(2);
        }
        if (st == kCLAuthorizationStatusNotDetermined) {
            [_manager requestWhenInUseAuthorization];
        }
        [_manager startUpdatingLocation];
    }
    return self;
}
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    CLLocation *loc = locations.lastObject;
    if (loc) {
        printf("%.7f,%.7f\n", loc.coordinate.latitude, loc.coordinate.longitude);
        fflush(stdout);
        exit(0);
    }
}
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    CLAuthorizationStatus st = manager.authorizationStatus;
    if (st == kCLAuthorizationStatusDenied || st == kCLAuthorizationStatusRestricted) {
        exit(2);
    }
    if (st != kCLAuthorizationStatusNotDetermined) {
        [manager startUpdatingLocation];
    }
}
- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    if ([error.domain isEqualToString:kCLErrorDomain] && error.code == kCLErrorLocationUnknown) {
        return;
    }
    exit(1);
}
@end

int main(void) {
    @autoreleasepool {
        LocDelegate *del = [[LocDelegate alloc] init];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            exit(3);
        });
        [[NSRunLoop mainRunLoop] run];
        (void)del;
    }
    return 0;
}
OBJC
      then
         rm -rf "$locApp"
         return 1
      fi
      codesign --force --sign - "$locApp" >/dev/null 2>&1 || true
   fi

   local clCoord
   clCoord=$("$locBin" 2>/dev/null | tr -d ' \t\r\n')
   if is_valid_coord "$clCoord"; then
      echo "$clCoord"
      return 0
   fi
   return 1
}

# Pilih lokasi
echo "Kantor:"
echo "1) Mampang Jamsostek"
echo "2) ULTG Bekasi"
echo "3) GUDANG TAMBUN"
echo "4) Lokasi saat ini"
read -p "Masukkan nomor kantor: " kantor
##
if [ "$kantor" == "1" ]; then
   # Mampang Jamsostek
   kantorId="AA128"
   latitude="-6.2337616"
   longitude="106.8214132"
elif [ "$kantor" == "2" ]; then
   # ULTG Bekasi
   kantorId="AA370"
   latitude="-6.2046715"
   longitude="106.9834873"
elif [ "$kantor" == "3" ]; then
   # GUDANG TAMBUN
   kantorId="AA408"
   latitude="-6.269886"
   longitude="107.048389"
elif [ "$kantor" == "4" ]; then
   # Lokasi saat ini (CoreLocation macOS -> fallback IP geolocation)
   echo "Mengambil lokasi saat ini..."
   kantorId=""
   locCoord=""
   locSource=""

   locCoord=$(get_corelocation_coord)
   if is_valid_coord "$locCoord"; then
      locSource="CoreLocation macOS"
   else
      locCoord=$(curl -fsS --connect-timeout 5 --max-time 10 "https://ipinfo.io/loc" 2>/dev/null | tr -d ' \t\r\n')
      if is_valid_coord "$locCoord"; then
         locSource="IP Geolocation (ipinfo.io - perkiraan kota/ISP)"
      else
         ipWhoJson=$(curl -fsS --connect-timeout 5 --max-time 10 "https://ipwho.is/" 2>/dev/null)
         if [ -n "$ipWhoJson" ]; then
            if command -v jq >/dev/null 2>&1; then
               locCoord=$(printf '%s' "$ipWhoJson" | jq -r 'select(.success == true) | "\(.latitude),\(.longitude)"' 2>/dev/null | tr -d ' \t\r\n')
            elif command -v python3 >/dev/null 2>&1; then
               locCoord=$(printf '%s' "$ipWhoJson" | python3 -c 'import sys,json; d=json.load(sys.stdin); print("{},{}".format(d["latitude"],d["longitude"])) if d.get("success") is True else None' 2>/dev/null | tr -d ' \t\r\n')
            fi
         fi
         if is_valid_coord "$locCoord"; then
            locSource="IP Geolocation (ipwho.is - perkiraan kota/ISP)"
         fi
      fi
   fi

   if ! is_valid_coord "$locCoord"; then
      echo "Gagal mengambil koordinat lokasi saat ini! Pastikan Location Services atau koneksi internet aktif."
      exit 1
   fi

   latitude="${locCoord%%,*}"
   longitude="${locCoord#*,}"

   echo "Sumber lokasi : ${locSource}"
   echo "Latitude      : ${latitude}"
   echo "Longitude     : ${longitude}"
   echo "kantorId      : (kosong)"
   echo "Google Maps   : https://www.google.com/maps?q=${latitude},${longitude}"
   if [ "$locSource" != "CoreLocation macOS" ]; then
      echo "Catatan: CoreLocation tidak tersedia/belum diizinkan, menggunakan perkiraan IP (bisa meleset beberapa km)."
      echo "         Untuk koordinat akurat, aktifkan Location Services di System Settings > Privacy & Security."
   fi
   read -p "Gunakan lokasi ini? (y/n): " confirmLoc
   if [ "$confirmLoc" != "y" ] && [ "$confirmLoc" != "Y" ]; then
      echo "Clock out dibatalkan."
      exit 0
   fi
else
   echo "Kantor tidak valid!"
   exit 1
fi

# List file foto di current dir (urut, aman untuk spasi & .jpg/.jpeg)
echo "File $(pwd):"
OLD_IFS="$IFS"
IFS='
'
set -f
files=($(find . -maxdepth 1 -type f \( -iname "*.jpg" -o -iname "*.jpeg" \) | sort))
set +f
IFS="$OLD_IFS"

if [ ${#files[@]} -eq 0 ]; then
   echo "Tidak ada file foto (.jpg/.jpeg) di folder ini."
   exit 1
fi

# Tampilkan daftar
for i in "${!files[@]}"; do
   echo "$((i + 1))) ${files[$i]#./}" # Remove leading "./"
done

# Pilih file
read -p "Masukkan nomor file: " index
if ! [[ "$index" =~ ^[0-9]+$ ]] || [ "$index" -lt 1 ] || [ "$index" -gt ${#files[@]} ]; then
   echo "Nomor file tidak valid!"
   exit 1
fi

FILE="${files[$((index - 1))]}"
photo="${files[$((index - 1))]#./}" # Remove leading "./"

if [ ! -f "$FILE" ] || [ ! -r "$FILE" ]; then
  echo "File not found or not readable: $FILE"
  exit 1
fi

# Validasi header JPEG (magic bytes FF D8 FF)
jpegHeader=$(od -An -tx1 -N3 "$FILE" 2>/dev/null | tr -d ' \t\n\r' | tr 'A-F' 'a-f')
if [ "$jpegHeader" != "ffd8ff" ]; then
  echo "File bukan gambar JPEG yang valid: $photo"
  exit 1
fi

# Ambil ukuran file
fileBytes=$(stat -c %s "$FILE" 2>/dev/null || stat -f %z "$FILE")
if ! [[ "$fileBytes" =~ ^[0-9]+$ ]] || [ "$fileBytes" -le 0 ]; then
  echo "Ukuran file foto tidak valid!"
  exit 1
fi
fileSize=$(( (fileBytes + 999) / 1000 ))  # Pembulatan ke atas (KB)

# Ambil dimensi asli gambar (width & height)
imgWidth=""
imgHeight=""
if command -v sips >/dev/null 2>&1; then
   imgWidth=$(sips -g pixelWidth "$FILE" 2>/dev/null | awk '/pixelWidth:/{print $2}')
   imgHeight=$(sips -g pixelHeight "$FILE" 2>/dev/null | awk '/pixelHeight:/{print $2}')
elif command -v identify >/dev/null 2>&1; then
   imgWidth=$(identify -format "%w" "$FILE" 2>/dev/null)
   imgHeight=$(identify -format "%h" "$FILE" 2>/dev/null)
fi

if ! [[ "$imgWidth" =~ ^[0-9]+$ ]] || [ "$imgWidth" -le 0 ]; then
   imgWidth="810"
fi
if ! [[ "$imgHeight" =~ ^[0-9]+$ ]] || [ "$imgHeight" -le 0 ]; then
   imgHeight="1080"
fi

# Nama file unik berformat kamera Android agar tidak bentrok/cache di CDN
uploadFilename="IMG_${fileTimestamp}_${ID_PEGAWAI}.jpg"

# Kirim POST request dengan multipart/form-data
# Jangan set Content-Type manual agar curl otomatis membuat boundary yang cocok dengan body
curl --connect-timeout 15 --max-time 60 "${BASE_URL}" \
-H "Expect:" \
-H "User-Agent: okhttp/4.9.0" \
-H "Authorization: Bearer ${TOKEN}" \
-F "appVersion=2.0.9" \
-F "deviceType=${DEVICE_TYPE}" \
-F "deviceId=${DEVICE_ID}" \
-F "idPegawai=${ID_PEGAWAI}" \
-F "lvl=${LEVEL}" \
-F "organisasi=AA" \
-F "inOut=0" \
-F "wfhWfo=1" \
-F "keterangan=" \
-F "accuracyLocation=13.154" \
-F "latitude=${latitude}" \
-F "longitude=${longitude}" \
-F "statusLocation=2" \
-F "kantorId=${kantorId}" \
-F "zona=7" \
-F "fileSize=${fileSize}" \
-F "height=${imgHeight}" \
-F "width=${imgWidth}" \
-F "tanggal=${tanggal}" \
-F "waktu=${waktu}" \
-F "file=@\"${FILE}\";filename=\"${uploadFilename}\";type=image/jpeg" \
-w "\nHTTP Status: %{http_code}\n"
