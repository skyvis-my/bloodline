# Usage: awk -f summary.awk results.csv
BEGIN { FS="," }
NR==1 { cpu=($9=="cpu_us_per_request"); next }
{
    if (($1!="reuse" && $1!="close") || $2<1 || $2>12 || ($4!="on" && $4!="off") ||
        $5<=0 || $7<=0 || (cpu && $9<=0) || seen[$1,$2,$4]++) {
        print "Invalid or duplicate row", NR
        bad=1
        exit 1
    }
    rate[$1,$2,$4]=$5+0
    cost[$1,$2,$4]=$9+0
    requests+=$7
}
function sort12(a,  i,j,x) {
    for (i=2;i<=12;i++) {
        x=a[i]
        for (j=i-1;j>=1 && a[j]>x;j--) a[j+1]=a[j]
        a[j+1]=x
    }
    return (a[6]+a[7])/2
}
function report(kind,   i,wins,paired) {
    wins=0
    for (i=1;i<=12;i++) {
        off[i]=rate[kind,i,"off"]
        on[i]=rate[kind,i,"on"]
        delta[i]=100*(on[i]/off[i]-1)
        if (delta[i]>0) wins++
        if (cpu) {
            a[i]=cost[kind,i,"off"]
            b[i]=cost[kind,i,"on"]
            change[i]=100*(b[i]/a[i]-1)
        }
    }
    paired=sort12(delta)
    printf "%s: off %.0f, on %.0f req/s; median paired %+.2f%%; middle 50%% [%+.2f%%, %+.2f%%]; %d/12 faster\n", kind,sort12(off),sort12(on),paired,(delta[3]+delta[4])/2,(delta[9]+delta[10])/2,wins
    if (cpu) printf "CPU: off %.3f, on %.3f us/req; median paired %+.2f%%\n",sort12(a),sort12(b),sort12(change)
}
END {
    if (bad || NR!=49) {print "Expected 12 complete pairs for each workload";exit 1}
    report("reuse")
    report("close")
    printf "%.0f requests\n",requests
}
