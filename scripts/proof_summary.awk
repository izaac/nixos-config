# Extract the SPARK proof summary block from gnatprove output.
# POSIX awk only; invoked as: LC_ALL=C awk -f scripts/proof_summary.awk FILE
/^Summary of SPARK analysis/,/^max steps used/
