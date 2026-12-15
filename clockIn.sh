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

# Pilih lokasi
echo "Kantor:"
echo "1) Mampang Jamsostek"
echo "2) ULTG Bekasi"
echo "3) GUDANG TAMBUN"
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
-F "inOut=1" \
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
