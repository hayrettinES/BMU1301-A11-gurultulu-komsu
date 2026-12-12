#!/bin/bash
# Ölçüm kampanyası: durumları iç içe (interleaved) ölçer, böylece laptoptan gelen
# yavaş kayma (bkz. PLAN.md) base/noisy/isolated'a eşit yansır.
#
#   scripts/campaign.sh [tekrar=5] [süre_sn=30] [senaryolar="cpu mem io"]
#
# Her tekrarda her senaryo için üç durum ölçülür; durumların sırası tekrardan tekrara
# döndürülür (base-noisy-iso, noisy-iso-base, iso-base-noisy) ki sıra etkisi de dengelensin.
# Başta bir ısınma ölçümü yapılır ve CSV'ye yazılmaz.
set -euo pipefail
REPS=${1:-5}
DUR=${2:-30}
SCNS=${3:-"cpu mem io"}
HERE=$(cd "$(dirname "$0")" && pwd)
CSV=$HERE/../results/runs.csv
ORDERS=("base noisy isolated" "noisy isolated base" "isolated base noisy")

echo "== ısınma (kaydedilmez)"
bash "$HERE/experiment.sh" none base 1 10 >/dev/null
sed -i '$d' "$CSV"

start=$(date +%s)
for rep in $(seq 1 "$REPS"); do
    order=${ORDERS[$(( (rep - 1) % 3 ))]}
    for scn in $SCNS; do
        for state in $order; do
            echo "== tekrar $rep/$REPS  $scn/$state"
            # experiment.sh rep sütununa 1 yazar; gerçek tekrar numarasını sonradan düzelt
            bash "$HERE/experiment.sh" "$scn" "$state" 1 "$DUR"
            sed -i '$ s/^\([^,]*,[^,]*,[^,]*\),1,/\1,'"$rep"',/' "$CSV"
        done
    done
done
echo "== bitti: $(( ($(date +%s) - start) / 60 )) dk"
