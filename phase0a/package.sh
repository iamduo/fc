source "$(dirname "$0")/env.sh"
"$PY" thumbnails.py
"$PY" - <<'PY' > .work/ref.tsv
import json
for row in json.load(open('private/key.json'))['photos']:
 print(row['scene'],row['reviewID'])
PY
while read -r k rid; do
  node clean.cjs ".work/$k.jpg" "Review/images/$rid.jpg"
done < .work/ref.tsv
"$PY" pack.py
