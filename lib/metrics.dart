import 'dart:math' as math;

class Sample {
  const Sample(this.cpuTotal, this.cpuIdle, this.ramTotal, this.ramAvailable,
      this.diskTotal, this.diskUsed, this.rx, this.tx, this.uptime, this.load, this.at, {this.cpuCores,this.diskRead,this.diskWrite});
  final int cpuTotal, cpuIdle, ramTotal, ramAvailable, diskTotal, diskUsed, rx, tx;
  final double uptime, load;
  // Online logical CPUs visible to the monitored Linux system, not physical cores.
  final int? cpuCores,diskRead,diskWrite;
  final DateTime at;

  static const command = r'''
LC_ALL=C
export LC_ALL
awk '/^cpu / {t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6; exit}' /proc/stat
awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {printf "%.0f %.0f\n", t*1024, a*1024}' /proc/meminfo
df -Pk / | awk 'NR==2 {printf "%.0f %.0f\n", $2*1024, $3*1024}'
awk 'NR>2 {gsub(/:/," ",$0); if ($1!="lo") {r+=$2; t+=$10}} END {printf "%.0f %.0f\n",r,t}' /proc/net/dev
awk '{print $1}' /proc/uptime
awk '{print $1}' /proc/loadavg
awk '/^cpu[0-9]+[[:space:]]/ {n++} END {print n+0}' /proc/stat
if [ -r /proc/diskstats ]; then awk '$3 ~ /^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|hd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$/ {r+=$6;w+=$10;n++} END {if(n) printf "%.0f %.0f\n",r*512,w*512;else print "- -"}' /proc/diskstats 2>/dev/null; else echo '- -'; fi
''';

  factory Sample.parse(String text, DateTime at) {
    final rows = text.trim().split(RegExp(r'\r?\n'));
    if (rows.length < 6 || rows.length > 8) throw const FormatException('Unexpected Linux metrics output');
    List<int> pair(int i) {
      final values = rows[i].trim().split(RegExp(r'\s+')).map((s) => double.parse(s).round()).toList();
      if (values.length != 2 || values.any((v) => v < 0)) {
        throw const FormatException('Invalid counters');
      }
      return values;
    }
    final c = pair(0), m = pair(1), d = pair(2), n = pair(3);
    if (m[0] == 0 || d[0] == 0) throw const FormatException('Missing memory or disk capacity');
    final cores = rows.length >= 7 ? int.tryParse(rows[6].trim()) : null;
    final io = rows.length==8?rows[7].trim().split(RegExp(r'\s+')).map(int.tryParse).toList():<int?>[];
    return Sample(c[0], c[1], m[0], m[1], d[0], d[1], n[0], n[1],
        double.parse(rows[4]), double.parse(rows[5]), at,
        cpuCores: cores != null && cores > 0 ? cores : null,
        diskRead:io.length==2&&io[0]!=null&&io[0]!>=0?io[0]:null,
        diskWrite:io.length==2&&io[1]!=null&&io[1]!>=0?io[1]:null);
  }

  double? cpuSince(Sample? old) {
    if (old == null || cpuTotal <= old.cpuTotal || cpuIdle < old.cpuIdle) return null;
    return (100 * (1 - (cpuIdle - old.cpuIdle) / (cpuTotal - old.cpuTotal))).clamp(0, 100).toDouble();
  }
  double get ram => (100 * (1 - ramAvailable / ramTotal)).clamp(0, 100).toDouble();
  double get disk => (100 * diskUsed / diskTotal).clamp(0, 100).toDouble();
  double? diskRate(Sample? old,bool write){
    final now=write?diskWrite:diskRead,before=write?old?.diskWrite:old?.diskRead;
    if(old==null||now==null||before==null||now<before)return null;
    final seconds=at.difference(old.at).inMilliseconds/1000;
    return seconds<=0?null:(now-before)/seconds;
  }
  double? rate(Sample? old, bool upload) {
    if (old == null) return null;
    final seconds = at.difference(old.at).inMilliseconds / 1000;
    final delta = upload ? tx - old.tx : rx - old.rx;
    return seconds <= 0 || delta < 0 ? null : math.max(0.0, delta / seconds);
  }
}
