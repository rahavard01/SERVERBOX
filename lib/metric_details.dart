import 'package:flutter/material.dart';
import 'server.dart';

enum MetricKind {cpu,memory,disk,network,system}
String metricCommand(MetricKind kind)=>switch(kind){
  MetricKind.cpu=>r'''
export LC_ALL=C
printf 'CPU information\n'
lscpu 2>/dev/null || grep -m1 'model name' /proc/cpuinfo
printf '\nLoad average\n'
cat /proc/loadavg
printf '\nPer-core utilization (1 second sample)\n'
a=$(mktemp) || exit 1
trap 'rm -f "$a"' EXIT HUP INT TERM
grep '^cpu[0-9]' /proc/stat > "$a"
sleep 1
awk 'NR==FNR {for(i=2;i<=9;i++) t[$1]+=$i;idle[$1]=$5+$6;next} /^cpu[0-9]/ {n=0;for(i=2;i<=9;i++)n+=$i;d=n-t[$1]; if(d>0)printf "%s: %.1f%%\n",$1,100*(1-($5+$6-idle[$1])/d)}' "$a" /proc/stat
''',
  MetricKind.memory=>r'''
export LC_ALL=C
free -h
printf '\nDetailed memory and swap (KiB)\n'
grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SReclaimable|Shmem|SwapTotal|SwapFree|Dirty|Active|Inactive):' /proc/meminfo
''',
  MetricKind.disk=>r'''
export LC_ALL=C
printf 'Mounted filesystems\n'
df -hT -x tmpfs -x devtmpfs
printf '\nBlock devices\n'
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT 2>/dev/null || true
''',
  MetricKind.network=>r'''
export LC_ALL=C
printf 'Interface addresses\n'
ip -brief address 2>/dev/null || true
printf '\nInterface link and traffic counters\n'
ip -s link 2>/dev/null || cat /proc/net/dev
''',
  MetricKind.system=>r'''
export LC_ALL=C
printf 'Hostname: '; hostname
printf 'Kernel: '; uname -srmo
printf '\nOperating system\n'
cat /etc/os-release 2>/dev/null || true
printf '\nUptime\n'; uptime
printf '\nLast boot\n'; uptime -s 2>/dev/null || true
''',
};
String metricTitle(MetricKind kind)=>switch(kind){
 MetricKind.cpu=>'Processor details',MetricKind.memory=>'Memory details',MetricKind.disk=>'Disk and partitions',MetricKind.network=>'Network interfaces',MetricKind.system=>'System information',
};
Future<void> showMetricDetails(BuildContext context,Server server,MetricKind kind) async {
  await showDialog<void>(context:context,builder:(_)=>_MetricDialog(server:server,kind:kind));
}
class _MetricDialog extends StatefulWidget {
 const _MetricDialog({required this.server,required this.kind});
 final Server server;
 final MetricKind kind;
 @override
 State<_MetricDialog> createState()=>_MetricDialogState();
}
class _MetricDialogState extends State<_MetricDialog>{
 late Future<CommandResult> result;
 @override
 void initState(){super.initState();result=widget.server.execute(metricCommand(widget.kind));}
 @override
 Widget build(BuildContext context)=>AlertDialog(title:Text(metricTitle(widget.kind)),content:SizedBox(width:720,height:420,child:FutureBuilder<CommandResult>(
  future:result,builder:(context,snapshot){
   if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
   if(snapshot.hasError)return Center(child:Text('Unable to read metrics: ${snapshot.error}'));
   final r=snapshot.data!;
   return SingleChildScrollView(child:SelectableText('${r.stdout}${r.stderr.isEmpty?'':'\n${r.stderr}'}',style:const TextStyle(fontFamily:'Consolas',fontSize:13,height:1.55)));
  })),actions:[OutlinedButton.icon(onPressed:()=>setState(()=>result=widget.server.execute(metricCommand(widget.kind))),icon:const Icon(Icons.refresh),label:const Text('Refresh')),FilledButton(onPressed:()=>Navigator.pop(context),child:const Text('Close'))]);
}
