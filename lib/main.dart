import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:screen_retriever/screen_retriever.dart';
import 'preferences.dart';
import 'anchored_select.dart';
import 'terminal.dart';
import 'scripts.dart';
import 'files.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'server.dart';
import 'server_status.dart';
import 'details.dart';
import 'batch.dart';
import 'management.dart';
import 'android_update.dart';
import 'profile_transfer.dart';
import 'about.dart';
import 'mobile_page_header.dart';

Rect fitWindow(Rect area, Rect? saved) {
  final width = math.min(saved?.width.clamp(840.0,1600.0).toDouble() ?? 1200.0, math.max(320.0,area.width-24));
  final height = math.min(saved?.height.clamp(520.0,1100.0).toDouble() ?? 760.0, math.max(300.0,area.height-24));
  final x = (saved?.left ?? area.center.dx-width/2).clamp(area.left,math.max(area.left,area.right-width)).toDouble();
  final y = (saved?.top ?? area.center.dy-height/2).clamp(area.top,math.max(area.top,area.bottom-height)).toDouble();
  return Rect.fromLTWH(x,y,width,height);
}
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs=Preferences();
  await prefs.load();
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    Rect area=const Rect.fromLTWH(0,0,1200,720);
    try {
      final displays=await screenRetriever.getAllDisplays();
      final primary=await screenRetriever.getPrimaryDisplay();
      var chosen=primary;
      for(final d in displays){
        final bounds=(d.visiblePosition??Offset.zero)&(d.visibleSize??d.size);
        if(prefs.bounds!=null&&bounds.contains(prefs.bounds!.center)){chosen=d;break;}
      }
      area=(chosen.visiblePosition??Offset.zero)&(chosen.visibleSize??chosen.size);
    } catch (_) {}
    final bounds=fitWindow(area,prefs.bounds);
    final options=WindowOptions(size:bounds.size,minimumSize:Size(math.min(840.0,bounds.width),math.min(520.0,bounds.height)),center:false,title:'SERVERBOX',titleBarStyle:TitleBarStyle.hidden);
    await windowManager.waitUntilReadyToShow(options,() async {
      await windowManager.setBounds(bounds);
      await windowManager.show();
      await windowManager.focus();
    });
  }
  runApp(ServerBox(preferences:prefs));
}
Future<void> toggleMaximize() async {
  if(await windowManager.isMaximized()){await windowManager.unmaximize();}else{await windowManager.maximize();}
}
class WindowChrome extends StatelessWidget {
  const WindowChrome({super.key,required this.child});
  final Widget child;
  Widget windowButton(BuildContext context, IconData icon, String label, VoidCallback action, {bool close = false}) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(width:44,height:36,child:Semantics(label:label,button:true,child:IconButton(
      onPressed:action,
      icon:Icon(icon,size:17),
      style:ButtonStyle(
        padding:const WidgetStatePropertyAll(EdgeInsets.zero),
        shape:const WidgetStatePropertyAll(RoundedRectangleBorder()),
        backgroundColor:WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.hovered) || states.contains(WidgetState.pressed) || states.contains(WidgetState.focused)
            ? close ? const Color(0xffc42b1c) : scheme.onSurface.withAlpha(states.contains(WidgetState.pressed) ? 30 : 17)
            : Colors.transparent),
        foregroundColor:WidgetStateProperty.resolveWith((states) =>
          close && (states.contains(WidgetState.hovered) || states.contains(WidgetState.pressed) || states.contains(WidgetState.focused))
            ? Colors.white : scheme.onSurfaceVariant),
        overlayColor:const WidgetStatePropertyAll(Colors.transparent),
      ),
    )));
  }
  @override
  Widget build(BuildContext context)=>Material(
    color:Theme.of(context).scaffoldBackgroundColor,
    child:Column(children:[
      SizedBox(height:36,child:Row(children:[
        Expanded(child:GestureDetector(behavior:HitTestBehavior.opaque,
          onPanStart:(_)=>unawaited(windowManager.startDragging()),
          onDoubleTap:()=>unawaited(toggleMaximize()),
          child:const SizedBox.expand())),
        windowButton(context, Icons.remove, 'Minimize', () => unawaited(windowManager.minimize())),
        windowButton(context, Icons.crop_square, 'Maximize or restore', () => unawaited(toggleMaximize())),
        windowButton(context, Icons.close, 'Close', () => unawaited(windowManager.close()), close:true),
      ])),
      Divider(height:1,thickness:1,color:Theme.of(context).colorScheme.onSurface.withAlpha(29)),
      Expanded(child:child),
    ]),
  );
}

const appVersion = String.fromEnvironment('SERVERBOX_VERSION', defaultValue: '0.3.20');
bool _healthAcknowledged = false;
Future<void> acknowledgeHealthyStartup() async {
  if (_healthAcknowledged || !Platform.isWindows ||
      Platform.environment['SERVERBOX_LAUNCHER'] != '1') return;
  final marker = Platform.environment['SERVERBOX_HEALTH_FILE'];
  if (marker == null || marker.isEmpty) return;
  try {
    await File(marker).writeAsString(appVersion, flush: true);
    _healthAcknowledged = true;
  } catch (_) {
    // No acknowledgement means the launcher keeps its previous known-good version.
  }
}

const accent = Color(0xff54b9ff);
const green = Color(0xff38d4a5);

bool matchesServerSearch(Server server,String query) {
  final term=query.trim().toLowerCase();
  return term.isEmpty || [server.name,server.host,server.group,server.user,'${server.host}:${server.port}'].any((value)=>value.toLowerCase().contains(term));
}

Color resourceColor(double? value,Brightness brightness) {
  final dark=brightness==Brightness.dark;
  if(value==null||!value.isFinite)return dark?const Color(0xff8595a8):const Color(0xff8996a3);
  if(value>=90)return dark?const Color(0xfff87171):const Color(0xffe04449);
  if(value>=70)return dark?const Color(0xfffbb054):const Color(0xffe28a12);
  return dark?const Color(0xff38d4a5):const Color(0xff16ae78);
}
enum OverviewTint { blue, green, orange }

// A shared gradient family for Overview summary cards and server cards.
LinearGradient overviewGradient(Brightness brightness, OverviewTint tint) {
  final dark = brightness == Brightness.dark;
  final colors = dark
      ? switch (tint) {
          OverviewTint.blue => const [Color(0xff233d54), Color(0xff182633), Color(0xff203247)],
          OverviewTint.green => const [Color(0xff20483e), Color(0xff182633), Color(0xff203b35)],
          OverviewTint.orange => const [Color(0xff3a3028), Color(0xff182633), Color(0xff203247)],
        }
      : switch (tint) {
          OverviewTint.blue => const [Color(0xffe9f5fd), Color(0xfffdfefe), Color(0xffeef5fc)],
          OverviewTint.green => const [Color(0xffe7f7ef), Color(0xfffdfefe), Color(0xffedf7f2)],
          OverviewTint.orange => const [Color(0xfffff3e7), Color(0xfffdfefe), Color(0xffeef5fc)],
        };
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: colors,
    stops: const [0, .55, 1],
  );
}

class ServerBox extends StatefulWidget {
  const ServerBox({super.key,this.preferences});
  final Preferences? preferences;
  @override
  State<ServerBox> createState()=>_ServerBoxState();
}
class _ServerBoxState extends State<ServerBox> with WindowListener {
  late final Preferences prefs=widget.preferences??Preferences();
  Timer? saveTimer;
  @override
  void initState(){super.initState();prefs.addListener(changed);if(Platform.isWindows&&widget.preferences!=null)windowManager.addListener(this);}
  void changed(){if(mounted)setState((){});}
  void saveBounds(){
    saveTimer?.cancel();
    saveTimer=Timer(const Duration(milliseconds:500),()async{
      try{if(!await windowManager.isMaximized()&&!await windowManager.isMinimized()){prefs.bounds=await windowManager.getBounds();await prefs.save();}}catch(_){}
    });
  }
  @override
  void onWindowMoved()=>saveBounds();
  @override
  void onWindowResized()=>saveBounds();
  @override
  void dispose(){saveTimer?.cancel();if(Platform.isWindows&&widget.preferences!=null)windowManager.removeListener(this);prefs.removeListener(changed);if(widget.preferences==null)prefs.dispose();super.dispose();}
  ThemeData theme(Brightness brightness){
    final dark=brightness==Brightness.dark;
    final scheme=ColorScheme.fromSeed(seedColor:dark?accent:const Color(0xff1677b9),brightness:brightness);
    // One geometry for workspace actions and dialog buttons. Colors, outlines
    // and disabled states still come from each Material button variant.
    const actionStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, 42)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
      alignment: Alignment.center,
      // Give Segoe UI equal leading above and below the label, rather than
      // relying on platform-dependent button text line metrics.
      textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 14, fontWeight: FontWeight.w500, height: 1.2, leadingDistribution: TextLeadingDistribution.even)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return ThemeData(useMaterial3:true,colorScheme:scheme,
      filledButtonTheme: const FilledButtonThemeData(style: actionStyle),
      outlinedButtonTheme: const OutlinedButtonThemeData(style: actionStyle),
      textButtonTheme: const TextButtonThemeData(style: actionStyle),
      elevatedButtonTheme: const ElevatedButtonThemeData(style: actionStyle),
      // Keep compact icon-only controls compact; native titlebar controls
      // retain their explicit Windows-specific square shape and height.
      iconButtonTheme: const IconButtonThemeData(style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
      )),
      appBarTheme:Platform.isAndroid?AppBarTheme(backgroundColor:dark?const Color(0xff10151f):const Color(0xffedf2f8),surfaceTintColor:Colors.transparent,systemOverlayStyle:SystemUiOverlayStyle(statusBarColor:Colors.transparent,statusBarIconBrightness:dark?Brightness.light:Brightness.dark,statusBarBrightness:dark?Brightness.dark:Brightness.light)):null,
      scaffoldBackgroundColor:dark?const Color(0xff10151f):const Color(0xffedf2f8),fontFamily:Platform.isWindows?'Segoe UI':null,
      cardTheme:CardThemeData(color:dark?const Color(0xff182230):Colors.white,elevation:1,
        shadowColor:dark?const Color(0x334a6a87):const Color(0x28536c88),
        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18),side:BorderSide(color:dark?const Color(0xff426580):const Color(0xffb5c8db),width:1))),
      splashFactory:InkRipple.splashFactory);
  }
  @override
  Widget build(BuildContext context)=>MaterialApp(title:'SERVERBOX',debugShowCheckedModeBanner:false,
    themeMode:prefs.theme,theme:theme(Brightness.light),darkTheme:theme(Brightness.dark),
    builder:(context,child){
      if(Platform.isWindows)return WindowChrome(child:child!);
      if(!Platform.isAndroid)return child!;
      final theme=Theme.of(context),dark=theme.brightness==Brightness.dark;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value:SystemUiOverlayStyle(statusBarColor:Colors.transparent,statusBarIconBrightness:dark?Brightness.light:Brightness.dark,statusBarBrightness:dark?Brightness.dark:Brightness.light,systemNavigationBarColor:theme.scaffoldBackgroundColor,systemNavigationBarIconBrightness:dark?Brightness.light:Brightness.dark,systemNavigationBarContrastEnforced:false),
        child:ColoredBox(color:theme.scaffoldBackgroundColor,child:child!));
    },
    home:Dashboard(preferences:prefs,mobile:Platform.isAndroid));
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.preferences, this.loadProfiles = Vault.load, this.mobile = false});
  final Preferences preferences;
  final Future<List<Server>> Function() loadProfiles;
  final bool mobile;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  bool foreground=true;
  String dismissedUpdate='';
  Server? dockerServer;
  final androidUpdate=AndroidUpdate();
  Timer? updateTimer;
  void startMonitoring(){timer?.cancel();if(!foreground)return;final delay=widget.mobile&&(page=='terminals'||(page=='detail'&&detailTab==1))?interval*2:interval;timer=Timer.periodic(Duration(seconds:delay),(_)=>unawaited(refresh()));}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(!widget.mobile)return;
    final active=state==AppLifecycleState.resumed;
    if(active==foreground)return;
    foreground=active;
    startMonitoring();
    if(active){unawaited(refresh());unawaited(androidUpdate.check());}
  }
  List<Server> servers = [];
  Timer? timer;
  bool loading = true, refreshing = false;
  bool refreshPending = false;
  Future<void> profileWrites = Future.value();

  // Serialize only local profile writes, never the SSH polling operation.
  Future<void> writeProfiles(Future<void> Function() action) {
    final next = profileWrites.then((_) async { if (mounted) await action(); });
    profileWrites = next.catchError((Object _) {});
    return next;
  }
  String? error;
  String filter = 'all';
  String serverSearch = '';
  final serverSearchController = TextEditingController();
  String group = '';
  String page='overview';
  Server? detailServer, fileServer;
  int detailTab=0;
  bool batchVisited=false;
  final hub=TerminalHub();
  final library=ScriptLibrary();
  int interval=8;
  List<String> get allGroups => {...prefs.groups,...servers.map((s)=>s.group).where((g)=>g.isNotEmpty)}.toList()..sort();
  Preferences get prefs=>widget.preferences;
  void hubChanged(){if(mounted)setState((){});}
  void navigate(String value){setState((){page=value;if(value=='batch')batchVisited=true;});if(widget.mobile)startMonitoring();}
  void open(Server s,int tab){setState((){detailServer=s;detailTab=tab;page='detail';});if(widget.mobile)startMonitoring();}
  void dashboardFilter(String value){setState((){filter=value;group='';page='overview';});if(widget.mobile)startMonitoring();}
  void preferencesChanged(){
    hub.fontSize=prefs.font;hub.maxLines=prefs.history;hub.darkTerminal=prefs.terminalDefault;hub.changed();
    for(final s in servers){s.connectTimeout=prefs.timeout;s.retryBase=prefs.retry;}
    if(interval!=prefs.interval){interval=prefs.interval;startMonitoring();}
    if(mounted)setState((){});
  }

  @override
  void initState() {
    super.initState();
    hub.verify = verify;
    prefs.addListener(preferencesChanged);hub.addListener(hubChanged);
    interval=prefs.interval;hub.fontSize=prefs.font;hub.maxLines=prefs.history;hub.darkTerminal=prefs.terminalDefault;
    unawaited(library.load());unawaited(load());
    startMonitoring();
    if(widget.mobile){WidgetsBinding.instance.addObserver(this);unawaited(androidUpdate.check());updateTimer=Timer.periodic(const Duration(minutes:30),(_){if(foreground)unawaited(androidUpdate.check());});}
  }
  Future<void> load() async {
    try { servers = await widget.loadProfiles(); } catch (_) { error = 'Could not read the local credential store.'; }
    if (!mounted) return;
    for(final s in servers){s.connectTimeout=prefs.timeout;s.retryBase=prefs.retry;}
    setState(() => loading = false);
    if (error == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(acknowledgeHealthyStartup());
      });
    }
    await refresh();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);updateTimer?.cancel();androidUpdate.dispose();timer?.cancel();serverSearchController.dispose();prefs.removeListener(preferencesChanged);hub.removeListener(hubChanged);hub.dispose();library.dispose();
    for (final server in servers) { server.dispose(); }
    super.dispose();
  }
  final _pendingPins = <(String, int), (String, Future<bool>)>{};
  Future<bool> verify(Server s, String key) async {
    final endpoint = (s.host, s.port);
    final pending = _pendingPins[endpoint];
    if (pending != null) {
      if (pending.$1 != key) return false;
      return await pending.$2 && !s.removed;
    }
    final result = _verifyHost(s, key);
    _pendingPins[endpoint] = (key, result);
    try {
      return await result;
    } finally {
      _pendingPins.remove(endpoint);
    }
  }

  Future<bool> _verifyHost(Server s, String key) async {
    if (s.removed) return false;
    final saved = await Vault.pin(s);
    if (s.removed) return false;
    if (saved != null) {
      if (saved != key && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('SSH host key changed for ${s.name}. Connection rejected.')));
      }
      return saved == key;
    }
    if (!mounted) return false;
    final accepted = await showDialog<bool>(context: context, barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify SSH host key'),
        content: SelectableText('Server: ${s.host}:${s.port}\n\n$key\n\nCompare this fingerprint with a trusted source before accepting.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Reject')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Trust this key')),
        ],
      ));
    if (accepted == true && !s.removed && mounted) { await Vault.setPin(s, key); return !s.removed; }
    return false;
  }
  Future<void> refresh({bool manual = false}) async {
    if (refreshing || loading || !mounted || !foreground) return;
    setState(() => refreshing = true);
    try {
      final snapshot = List<Server>.of(servers);
      // Established connections can refresh in bounded parallel batches.
      final connected = snapshot.where((s) => s.sample != null).toList();
      for (var i = 0; i < connected.length; i += 8) {
        await Future.wait(connected.skip(i).take(8).map((s) => s.poll((key) => verify(s, key), manual: manual)));
        if (mounted) setState(() {});
      }
      // First-time trust prompts are serialized.
      for (final server in snapshot.where((s) => !connected.contains(s))) {
        if (!mounted || !servers.contains(server)) continue;
        await server.poll((key) => verify(server, key), manual: manual);
        if (mounted) setState(() {});
      }
    } finally {
      if (mounted) {
        setState(() => refreshing = false);
        if (refreshPending) {
          refreshPending = false;
          unawaited(refresh());
        }
      }
    }
  }

  void refreshAfterProfileChange() {
    if (!mounted) return;
    if (refreshing) { refreshPending = true; return; }
    unawaited(refresh());
  }

  Future<void> addServer() async {
    final result = await showDialog<Server>(context: context, builder: (_) => AddServerDialog(groups:allGroups));
    if (result == null || !mounted) return;
    try {
      await writeProfiles(() async {
        result.connectTimeout=prefs.timeout;result.retryBase=prefs.retry;
        final next = [...servers, result];
        await Vault.save(next);
        if (!mounted) return;
        setState(() => servers = next);
        refreshAfterProfileChange();
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save server securely.')));
    }
  }

  Future<void> edit(Server s) async {
    if (s.removed || !servers.contains(s)) return;
    final updated = await showDialog<Server>(context: context, builder: (_) => AddServerDialog(existing:s,groups:allGroups));
    if (updated == null || !mounted) return;
    try {
      await writeProfiles(() async {
        // Resolve the live profile by ID after previous local writes complete.
        final current = servers.where((item) => item.id == s.id).firstOrNull;
        if (current == null || current.removed) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('This profile no longer exists.')));
          return;
        }
        updated.connectTimeout=prefs.timeout;updated.retryBase=prefs.retry;
        final next = servers.map((item) => identical(item,current) ? updated : item).toList();
        await Vault.save(next);
        if (!mounted) return;
        if (current.sameConnection(updated)) {
          // A cosmetic edit keeps monitoring, SSH sessions and chart history.
          setState(() {
            current.updateMetadata(updated);
            if (group.isNotEmpty && !allGroups.contains(group)) group='';
          });
          hub.changed();
        } else {
          // New credentials/endpoint require a fresh connection. Retire the
          // previous instance so an in-flight poll cannot revive it.
          current.dispose();
          setState(() {
            servers = next;
            if (detailServer==current) {detailServer=null;page='overview';}
            if (fileServer==current) fileServer=null;
            if (group.isNotEmpty && !allGroups.contains(group)) group='';
          });
          hub.removeServer(current);
          refreshAfterProfileChange();
        }
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not update profile securely.')));
    }
  }

  Future<void> remove(Server s) async {
    if (s.removed || !servers.contains(s)) return;
    final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Remove ${s.name}?'), content: const Text('Only the local saved profile will be removed.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove'))]));
    if (yes != true || !mounted) return;
    try {
      await writeProfiles(() async {
        final current = servers.where((item) => item.id == s.id).firstOrNull;
        if (current == null) return;
        final next = servers.where((e) => e != current).toList();
        await Vault.save(next);
        if (!mounted) return;
        current.dispose();
        setState(() { servers = next; group = ''; if(detailServer==current){detailServer=null;page='overview';} if(fileServer==current)fileServer=null; });
        hub.removeServer(current);
      });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not remove profile.')));
    }
  }

  Widget nav(String label,IconData icon,String target,{int? count}){
    final selected=page==target;
    final scheme=Theme.of(context).colorScheme;
    return Padding(padding:const EdgeInsets.only(bottom:5),child:Material(
      color:selected?scheme.primary.withAlpha(35):Colors.transparent,borderRadius:BorderRadius.circular(12),
      child:InkWell(borderRadius:BorderRadius.circular(12),onTap:()=>target=='overview'?dashboardFilter('all'):navigate(target),
        child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:13),child:Row(children:[
          Icon(icon,size:20,color:selected?scheme.primary:scheme.onSurfaceVariant),const SizedBox(width:11),
          Expanded(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:selected?FontWeight.w700:FontWeight.w500,color:selected?scheme.primary:null))),
          if(count!=null&&count>0)Text('$count',style:TextStyle(color:scheme.primary,fontSize:12)),
        ])))));
  }
  Widget groupPicker(List<String> groups,{double width=170})=>AnchoredSelect<String>(
    width:width,label:group.isEmpty?'All groups':group,icon:Icons.folder_outlined,compact:widget.mobile,
    options:[for(final g in ['',...groups])SelectOption(g,g.isEmpty?'All groups':g,icon:g==group?Icons.check:Icons.folder_outlined)],
    onSelected:(v)=>setState(()=>group=v),
  );
  Future<void> createGroup() async {
    final input=TextEditingController();
    String? error;
    final value=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:const Text('New group'),
      content:SizedBox(width:340,child:TextField(controller:input,autofocus:true,maxLength:60,decoration:InputDecoration(labelText:'Group name',errorText:error,border:OutlineInputBorder(borderRadius:BorderRadius.circular(13))))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){
          final name=input.text.trim();
          if(name.isEmpty||allGroups.any((g)=>g.toLowerCase()==name.toLowerCase())){update(()=>error='Enter a unique group name');return;}
          Navigator.pop(ctx,name);
        },child:const Text('Create'))],
    )));
    input.dispose();
    if(value==null||!mounted)return;
    prefs.change(()=>prefs.groups=[...allGroups,value]..sort());
  }
  Future<void> deleteGroup(String name)async{
    if(servers.any((s)=>s.group==name))return;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Delete $name?'),content:const Text('Only the empty group will be removed.'),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete')),
    ]));
    if(yes!=true||!mounted)return;
    prefs.change(()=>prefs.groups=prefs.groups.where((g)=>g!=name).toList());
    if(group==name)setState(()=>group='');
  }
  @override
  Widget build(BuildContext context){
    final groups=allGroups;
    if(widget.mobile)return mobileDashboard(groups);
    final live=hub.sessions.where((s)=>!s.ended).length;
    final scheme=Theme.of(context).colorScheme;
    return Scaffold(body:Row(children:[
      Container(width:212,decoration:BoxDecoration(color:scheme.surface,border:Border(right:BorderSide(color:scheme.outlineVariant))),padding:const EdgeInsets.fromLTRB(13,10,13,10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Padding(padding:EdgeInsets.symmetric(horizontal:7,vertical:8),child:Row(children:[Icon(Icons.dns_rounded,color:accent,size:27),SizedBox(width:9),Expanded(child:Text('SERVERBOX',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:17,fontWeight:FontWeight.w800,letterSpacing:.8)))])),
        const SizedBox(height:18),
        Expanded(child:ListView(children:[
          const Padding(padding:EdgeInsets.fromLTRB(12,0,0,9),child:Text('WORKSPACE',style:TextStyle(fontSize:10,letterSpacing:1.6,color:Colors.grey))),
          nav('Overview',Icons.space_dashboard_outlined,'overview'),
          nav('Terminals',Icons.terminal,'terminals',count:live),
          nav('File manager',Icons.folder_open_outlined,'files'),
          nav('Batch scripts',Icons.code,'batch'),
          nav('Groups',Icons.folder_copy_outlined,'groups'),
          const Divider(height:25),
          const Padding(padding:EdgeInsets.fromLTRB(12,0,0,8),child:Text('PREFERENCES',style:TextStyle(fontSize:10,letterSpacing:1.6,color:Colors.grey))),
          nav('Settings',Icons.settings_outlined,'settings'),
          nav('Profile transfer',Icons.swap_horiz,'profile-transfer'),
          nav('Updates',Icons.refresh,'updates'),
          nav('About',Icons.info_outline,'about'),
        ])),
        const Padding(padding:EdgeInsets.all(10),child:Text('v$appVersion',style:TextStyle(fontSize:11,color:Colors.grey))),
      ])),
      Expanded(child:IndexedStack(index:page=='batch'?1:0,children:[
        page=='detail'&&detailServer!=null?ServerDetails(key:ValueKey('${detailServer!.id}:$detailTab'),server:detailServer!,hub:hub,library:library,initialTab:detailTab,embedded:true,onBack:()=>navigate('overview')):
        Padding(padding:const EdgeInsets.fromLTRB(24,16,24,20),child:switch(page){
          'terminals'=>TerminalWorkspace(hub:hub,servers:servers),
          'files'=>filePage(),
          'settings'=>SettingsWorkspace(prefs:prefs,version:appVersion,preferencesOnly:true),
          'profile-transfer'=>desktopPreferencePage('Profile transfer',ProfileTransfer(servers:servers,onImport:importProfiles,mobile:true)),
          'updates'=>desktopPreferencePage('Updates',WindowsUpdatePanel(version:appVersion)),
          'about'=>desktopPreferencePage('About',AboutPanel(version:appVersion,platform:'Windows',showTitle:false)),
          'groups'=>groupsPage(groups),
          _=>overview(groups),
        }),
        batchVisited?BatchWorkspace(servers:servers,library:library,embedded:true):const SizedBox.shrink(),
      ])),
    ]));
  }
  Widget desktopPreferencePage(String title,Widget content)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(title,style:const TextStyle(fontSize:30,fontWeight:FontWeight.w700)),
    const SizedBox(height:18),
    Expanded(child:ListView(children:[content])),
  ]);
  Future<int> importProfiles(List<Server> incoming)async{
    var imported=0;
    await writeProfiles(()async{
      final known=servers.map((s)=>s.id).toSet();
      final added=<Server>[];
      for(final s in incoming){
        if(!known.add(s.id))continue;
        s.connectTimeout=prefs.timeout;s.retryBase=prefs.retry;added.add(s);
      }
      if(added.isEmpty)return;
      final next=[...servers,...added];
      await Vault.save(next);
      if(!mounted)return;
      setState(()=>servers=next);imported=added.length;refreshAfterProfileChange();
    });
    return imported;
  }

  Widget mobileDashboard(List<String> groups){
    final detail=page=='detail'&&detailServer!=null;
    final terminal=page=='terminals'||(detail&&detailTab==1);
    final index=switch(page){'terminals'=>1,'files'=>2,'docker'=>3,'more'||'groups'||'settings'||'batch'||'profile-transfer'||'updates'||'about'=>4,_=>0};
    void back(){FocusManager.instance.primaryFocus?.unfocus();navigate(index==4&&page!='more'?'more':'overview');}
    Widget body;
    if(detail){
      body=ServerDetails(key:ValueKey('${detailServer!.id}:$detailTab'),server:detailServer!,hub:hub,library:library,initialTab:detailTab,embedded:true,onBack:back,onEdit:()=>edit(detailServer!),mobile:true);
    }else if(page=='terminals'){
      body=TerminalWorkspace(hub:hub,servers:servers,mobile:true,library:library,onBack:back);
    }else if(page=='files'){
      body=mobileServerWorkspace('File manager',fileServer,(s)=>setState(()=>fileServer=s),(s)=>FileWorkspace(key:ValueKey(s.id),server:s));
    }else if(page=='docker'){
      body=mobileServerWorkspace('Docker',dockerServer,(s)=>setState(()=>dockerServer=s),(s)=>ManagementWorkspace(key:ValueKey(s.id),server:s,kind:ManagementKind.docker));
    }else if(page=='batch'){
      body=BatchWorkspace(servers:servers,library:library,embedded:true,mobile:true,onBack:back);
    }else if(page=='groups'){
      body=groupsPage(groups,showTitle:false);
    }else if(page=='settings'){
      body=SettingsWorkspace(prefs:prefs,version:appVersion,preferencesOnly:true,showTitle:false);
    }else if(page=='profile-transfer'){
      body=ListView(children:[ProfileTransfer(servers:servers,onImport:importProfiles,mobile:true)]);
    }else if(page=='updates'){
      body=ListView(children:[AndroidUpdatePanel(updater:androidUpdate,version:appVersion,mobile:true)]);
    }else if(page=='about'){
      body=ListView(children:[AboutPanel(version:appVersion,platform:'Android',showTitle:false)]);
    }else if(page=='more'){
      body=ListView(children:[
        const Text('More',style:TextStyle(fontSize:28,fontWeight:FontWeight.w700)),
        const SizedBox(height:12),
        moreCard(Icons.code,'Batch scripts','Run commands across multiple servers',()=>navigate('batch')),
        moreCard(Icons.folder_copy_outlined,'Groups','Organize your servers',()=>navigate('groups')),
        moreCard(Icons.settings_outlined,'Settings','Manage application preferences',()=>navigate('settings')),
        moreCard(Icons.swap_horiz,'Profile transfer','Export and import encrypted profiles',()=>navigate('profile-transfer')),
        moreCard(Icons.refresh,'Updates','Check for application updates',()=>navigate('updates')),
        moreCard(Icons.info_outline,'About','Application information',()=>navigate('about')),
      ]);
    }else{
      body=mobileOverview(groups);
    }
    final subTitle=switch(page){'groups'=>'Groups','settings'=>'Settings','profile-transfer'=>'Profile transfer','updates'=>'Updates','about'=>'About',_=>null};
    if(subTitle!=null){body=Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[MobilePageHeader(title:subTitle,onBack:back),const SizedBox(height:12),Expanded(child:body)]);}
    return PopScope(canPop:page=='overview',onPopInvokedWithResult:(didPop,result){if(!didPop)back();},child:Scaffold(
      body:SafeArea(child:Padding(padding:detail?EdgeInsets.zero:const EdgeInsets.fromLTRB(12,8,12,8),child:body)),
      bottomNavigationBar:terminal||detail?null:NavigationBar(height:68,selectedIndex:index,onDestinationSelected:(i){FocusManager.instance.primaryFocus?.unfocus();if(i==0)dashboardFilter('all');else navigate(['overview','terminals','files','docker','more'][i]);},destinations:const [
        NavigationDestination(icon:Icon(Icons.space_dashboard_outlined),label:'Overview'),
        NavigationDestination(icon:Icon(Icons.terminal),label:'Terminal'),
        NavigationDestination(icon:Icon(Icons.folder_open_outlined),label:'Files'),
        NavigationDestination(icon:Icon(Icons.inventory_2_outlined),label:'Docker'),
        NavigationDestination(icon:Icon(Icons.more_horiz),label:'More'),
      ]),
    ));
  }

  Widget moreCard(IconData icon,String title,String subtitle,VoidCallback action){
    final scheme=Theme.of(context).colorScheme;
    return Padding(padding:const EdgeInsets.only(bottom:8),child:Card(clipBehavior:Clip.antiAlias,child:InkWell(onTap:action,child:Padding(
      padding:const EdgeInsets.all(14),
      child:Row(children:[
        Container(width:46,height:46,decoration:BoxDecoration(color:scheme.primary.withAlpha(25),borderRadius:BorderRadius.circular(12)),child:Icon(icon,color:scheme.primary,size:24)),
        const SizedBox(width:14),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(title,style:const TextStyle(fontSize:16,fontWeight:FontWeight.w600)),
          const SizedBox(height:4),
          Text(subtitle,style:TextStyle(fontSize:12,color:scheme.onSurfaceVariant)),
        ])),
        const SizedBox(width:8),
        Icon(Icons.chevron_right,color:scheme.onSurfaceVariant),
      ]),
    ))));
  }

  Widget mobileServerWorkspace(String title,Server? selected,ValueChanged<Server> choose,Widget Function(Server) content){
    final current=servers.contains(selected)?selected:null;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(title,style:const TextStyle(fontSize:26,fontWeight:FontWeight.w700)),
      const SizedBox(height:12),
      LayoutBuilder(builder:(context,c)=>AnchoredSelect<Server>(
        width:c.maxWidth,label:current?.name??'Choose server',icon:Icons.dns_outlined,compact:true,
        options:[for(final s in servers)SelectOption(s,s.name,enabled:s.sample!=null,icon:s==current?Icons.check:s.sample!=null?Icons.dns_outlined:Icons.cloud_off)],
        onSelected:choose)),
      const SizedBox(height:12),
      Expanded(child:current==null?Center(child:Text(servers.isEmpty?'Add a server in Overview first.':'Choose an online server.')):content(current)),
    ]);
  }

  Widget mobileOverview(List<String> groups){
    final visible=servers.where((s)=>(filter=='all'||(filter=='online'&&s.sample!=null)||(filter=='unreachable'&&s.error!=null))&&(group.isEmpty||s.group==group)&&matchesServerSearch(s,serverSearch)).toList();
    final online=servers.where((s)=>s.sample!=null).length,failed=servers.where((s)=>s.error!=null).length;
    Widget tile(String label,int count,String target,OverviewTint tint)=>Expanded(child:Card(clipBehavior:Clip.antiAlias,child:InkWell(onTap:()=>dashboardFilter(target),child:Container(
      decoration:BoxDecoration(gradient:overviewGradient(Theme.of(context).brightness,tint)),padding:const EdgeInsets.symmetric(horizontal:9,vertical:12),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11)),Text('$count',style:const TextStyle(fontSize:24,fontWeight:FontWeight.w700))])))));
    return Column(children:[
      Row(children:[const Icon(Icons.dns_rounded,color:accent),const SizedBox(width:8),const Expanded(child:Text('SERVERBOX',style:TextStyle(fontWeight:FontWeight.w800,letterSpacing:.8))),
        IconButton(tooltip:'Refresh servers',onPressed:loading||refreshing?null:()=>refresh(manual:true),icon:refreshing?const SizedBox.square(dimension:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.refresh)),
        IconButton.filled(tooltip:'Add server',onPressed:loading||error!=null?null:addServer,icon:const Icon(Icons.add)),
      ]),
      ListenableBuilder(listenable:androidUpdate,builder:(context,_){
        if(androidUpdate.state!='ready'||androidUpdate.version==dismissedUpdate)return const SizedBox.shrink();
        return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('A new version of SERVERBOX is ready to install.'),
          Wrap(spacing:8,children:[TextButton(onPressed:()=>setState(()=>dismissedUpdate=androidUpdate.version),child:const Text('Later')),FilledButton(onPressed:androidUpdate.busy?null:androidUpdate.install,child:const Text('Install'))]),
        ])));
      }),
      const SizedBox(height:8),
      Row(children:[tile('Total',servers.length,'all',OverviewTint.blue),tile('Online',online,'online',OverviewTint.green),tile('Unreachable',failed,'unreachable',OverviewTint.orange)]),
      const SizedBox(height:8),
      LayoutBuilder(builder:(context,c){
        final dark=Theme.of(context).brightness==Brightness.dark;
        final border=Color(dark?0xff3b5068:0xffc7d5e4);
        final surface=dark?const Color(0xff182230):Colors.white;
        final width=(c.maxWidth-8)/2;
        final outline=OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide(color:border));
        return Row(children:[
          SizedBox(width:width,height:42,child:TextField(controller:serverSearchController,onChanged:(v)=>setState(()=>serverSearch=v),
            style:const TextStyle(fontSize:13,fontWeight:FontWeight.w500),textAlignVertical:TextAlignVertical.center,
            decoration:InputDecoration(isDense:true,filled:true,fillColor:surface,prefixIcon:Icon(Icons.search,size:18,color:Theme.of(context).colorScheme.primary),
              prefixIconConstraints:const BoxConstraints(minWidth:32,minHeight:42),hintText:'Search servers',hintStyle:const TextStyle(fontSize:13),
              contentPadding:const EdgeInsets.only(right:6),border:outline,enabledBorder:outline,focusedBorder:outline.copyWith(borderSide:BorderSide(color:Theme.of(context).colorScheme.primary))))),
          const SizedBox(width:8),groupPicker(groups,width:width),
        ]);
      }),
      const SizedBox(height:8),
      Expanded(child:RefreshIndicator(onRefresh:()=>refresh(manual:true),child:LayoutBuilder(builder:(context,c){
        if(loading||error!=null||visible.isEmpty)return ListView(physics:const AlwaysScrollableScrollPhysics(),children:[const SizedBox(height:70),Center(child:loading?const CircularProgressIndicator():Text(error??(servers.isEmpty?'Connect your first server':'No servers in this view')))]);
        // Let mobile cards measure their actual content. Errors and accessibility
        // text scaling must never be constrained to a fixed grid tile height.
        final columns=c.maxWidth>=700?2:1;
        Widget card(Server s)=>ServerCard(key:ValueKey(s.id),server:s,compact:true,onOpen:()=>open(s,0),onTerminal:()=>open(s,1),onEdit:()=>edit(s),onRemove:()=>remove(s));
        return ListView.builder(physics:const AlwaysScrollableScrollPhysics(),itemCount:(visible.length+columns-1)~/columns,itemBuilder:(_,i){
          final start=i*columns;
          return Padding(padding:const EdgeInsets.only(bottom:8),child:columns==1?card(visible[start]):Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Expanded(child:card(visible[start])),const SizedBox(width:8),
            Expanded(child:start+1<visible.length?card(visible[start+1]):const SizedBox.shrink()),
          ]));
        });
      }))),
    ]);
  }

  Widget groupsPage(List<String> groups,{bool showTitle=true})=>ListView(children:[
    Row(mainAxisAlignment:MainAxisAlignment.end,children:[if(showTitle)const Expanded(child:Text('Groups',style:TextStyle(fontSize:30,fontWeight:FontWeight.w700))),FilledButton.icon(onPressed:createGroup,icon:const Icon(Icons.add),label:const Text('New group'))]),
    const SizedBox(height:8),const Text('Create groups and assign servers to them from the server profile.',style:TextStyle(color:Colors.grey)),
    const SizedBox(height:16),
    Card(child:ListTile(leading:const Icon(Icons.dns),title:const Text('All servers'),trailing:Text('${servers.length}'),onTap:()=>setState((){group='';filter='all';page='overview';}))),
    for(final g in groups)Card(child:ListTile(leading:const Icon(Icons.folder_outlined),title:Text(g),
      subtitle:Text('${servers.where((s)=>s.group==g).length} servers'),
      trailing:Row(mainAxisSize:MainAxisSize.min,children:[
        if(!servers.any((s)=>s.group==g))IconButton(tooltip:'Delete empty group',onPressed:()=>deleteGroup(g),icon:const Icon(Icons.delete_outline,size:19)),
        const Icon(Icons.chevron_right,size:19),
      ]),onTap:()=>setState((){group=g;filter='all';page='overview';}))),
    if(groups.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('No groups yet. Use New group to create one.')),
  ]);
  Widget filePage()=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[const Expanded(child:Text('File manager',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:28,fontWeight:FontWeight.w700))),
      AnchoredSelect<Server>(label:fileServer?.name??'Choose server',width:210,icon:Icons.dns_outlined,
        options:[for(final s in servers)SelectOption(s,s.name,enabled:s.sample!=null,icon:s==fileServer?Icons.check:s.sample!=null?Icons.dns_outlined:Icons.cloud_off)],
        onSelected:(s)=>setState(()=>fileServer=s)),
    ]),
    const SizedBox(height:16),
    Expanded(child:fileServer==null?Center(child:Text(servers.isEmpty?'Add a server in Overview first.':'Choose an online server to browse files.')):FileWorkspace(key:ValueKey(fileServer!.id),server:fileServer!)),
  ]);
  Widget overview(List<String> groups){
    final visible=servers.where((s)=>(filter=='all'||(filter=='online'&&s.sample!=null)||(filter=='unreachable'&&s.error!=null))&&(group.isEmpty||s.group==group)&&matchesServerSearch(s,serverSearch)).toList();
    final online=servers.where((s)=>s.sample!=null).length;
    final failed=servers.where((s)=>s.error!=null).length;
    final alerts=servers.where((s)=>(s.cpu??0)>=90||(s.sample?.ram??0)>=90||(s.sample?.disk??0)>=90).length;
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      LayoutBuilder(builder:(context,c){
        final title=Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(filter=='online'?'Online servers':filter=='unreachable'?'Unreachable servers':'Infrastructure',style:const TextStyle(fontSize:28,fontWeight:FontWeight.w700)),
          const SizedBox(height:4),const Text('Your servers, in one place.',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.grey)),
        ]);
        final toolbarDark=Theme.of(context).brightness==Brightness.dark;
        final toolbarSurface=toolbarDark?const Color(0xff182230):Colors.white;
        final toolbarBorder=toolbarDark?const Color(0xff3b5068):const Color(0xffc7d5e4);
        final toolbar=Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,alignment:WrapAlignment.end,children:[
          SizedBox(width:42,height:42,child:Tooltip(message:'Refresh servers',child:OutlinedButton(
            onPressed:loading||refreshing||error!=null||servers.isEmpty?null:()=>unawaited(refresh(manual:true)),
            style:ButtonStyle(
              padding:const WidgetStatePropertyAll(EdgeInsets.zero),
              backgroundColor:WidgetStatePropertyAll(toolbarSurface),
              side:WidgetStatePropertyAll(BorderSide(color:toolbarBorder)),
              shape:const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.all(Radius.circular(12)))),
            ),
            child:refreshing?const SizedBox.square(dimension:17,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.refresh,size:20),
          ))),
          SizedBox(width:c.maxWidth>=850?180:146,height:42,child:TextField(
            controller:serverSearchController,onChanged:(value)=>setState(()=>serverSearch=value),
            style:const TextStyle(fontSize:13,fontWeight:FontWeight.w500),
            textAlignVertical:TextAlignVertical.center,
            decoration:InputDecoration(
              hintText:'Search servers',isDense:true,filled:true,
              fillColor:toolbarSurface,
              prefixIcon:Icon(Icons.search,size:18,color:Theme.of(context).colorScheme.primary),
              prefixIconConstraints:const BoxConstraints(minWidth:38,minHeight:42),
              contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:0),
              suffixIcon:serverSearch.isEmpty?null:IconButton(tooltip:'Clear search',padding:EdgeInsets.zero,icon:const Icon(Icons.close,size:16),onPressed:(){serverSearchController.clear();setState(()=>serverSearch='');}),
              suffixIconConstraints:const BoxConstraints(minWidth:30,minHeight:30),
              border:OutlineInputBorder(borderRadius:BorderRadius.circular(12)),
              enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide(color:toolbarBorder)),
              focusedBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide(color:Color.lerp(Theme.of(context).brightness==Brightness.dark?const Color(0xff3b5068):const Color(0xffc7d5e4),Theme.of(context).brightness==Brightness.dark?const Color(0xff8acbff):const Color(0xff1268a8),.45)!)),
            ),
          )),
          groupPicker(groups,width:c.maxWidth>=850?170:142),
          SizedBox(height:42,child:FilledButton.icon(onPressed:loading||error!=null?null:addServer,
            icon:const Icon(Icons.add,size:19),label:const Text('Add server'))),
        ]);
        if(c.maxWidth<850)return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[title,const SizedBox(height:12),Align(alignment:Alignment.centerRight,child:toolbar)]);
        return Row(children:[Expanded(child:title),const SizedBox(width:12),toolbar]);
      }),
      const SizedBox(height:18),
      Row(children:[
        Expanded(child:summary('Total servers',servers.length,Icons.dns_outlined,accent,'all')),
        const SizedBox(width:10),Expanded(child:summary('Online',online,Icons.check_circle_outline,green,'online')),
        const SizedBox(width:10),Expanded(child:summary('Unreachable',failed,Icons.error_outline,Colors.orangeAccent,'unreachable')),
      ]),
      if(prefs.alerts&&(alerts>0||failed>0))Padding(padding:const EdgeInsets.fromLTRB(4,14,4,4),child:Text('$alerts high resource · $failed unreachable',style:const TextStyle(color:Colors.orangeAccent))),
      const SizedBox(height:14),
      Expanded(child:loading?const Center(child:CircularProgressIndicator()):error!=null?Center(child:Text(error!)):
        visible.isEmpty?Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
          const Icon(Icons.dns_outlined,size:52,color:accent),const SizedBox(height:12),Text(servers.isEmpty?'Connect your first server':'No servers in this view',textAlign:TextAlign.center,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w700)),
          const SizedBox(height:6),Text(servers.isEmpty?'Live Linux metrics over SSH. No agent required.':'Try another search, group or filter.',textAlign:TextAlign.center),
          if(servers.isEmpty)...[const SizedBox(height:12),OutlinedButton(onPressed:addServer,child:const Text('Add a server'))],
        ])):LayoutBuilder(builder:(context,c)=>GridView.builder(
          gridDelegate:SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:c.maxWidth>=1100?3:c.maxWidth>=660?2:1,crossAxisSpacing:14,mainAxisSpacing:14,mainAxisExtent:300.0+math.max(0.0,(MediaQuery.textScalerOf(context).scale(14)-14)*7)+(visible.any((s)=>s.error!=null)?12.0:0.0)),
          itemCount:visible.length,itemBuilder:(_,i)=>ServerCard(server:visible[i],onOpen:()=>open(visible[i],0),onTerminal:()=>open(visible[i],1),onEdit:()=>edit(visible[i]),onRemove:()=>remove(visible[i])),
        ))),
    ]);
  }
  Widget summary(String label,int value,IconData icon,Color color,String target)=>Card(clipBehavior:Clip.antiAlias,child:InkWell(onTap:()=>dashboardFilter(target),child:Container(
    decoration:BoxDecoration(gradient:overviewGradient(Theme.of(context).brightness, target=='online'?OverviewTint.green:target=='unreachable'?OverviewTint.orange:OverviewTint.blue)),
    padding:const EdgeInsets.all(12),child:Row(children:[
      Icon(icon,color:color,size:25),const SizedBox(width:9),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(label,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:12)),Text('$value',style:const TextStyle(fontSize:26,fontWeight:FontWeight.w700)),
      ])),if(filter==target)Icon(Icons.check_circle,size:14,color:color),
    ]))));
}

String cpuCoreLabel(int? count) => count==null||count<=0?'—':count==1?'1 Core':'$count Cores';

String compactUptime(double? seconds) {
  if (seconds==null||!seconds.isFinite||seconds<0) return '—';
  final minutes=seconds~/60;
  final days=minutes~/1440,hours=(minutes%1440)~/60,mins=minutes%60;
  if(days>0)return '${days}d ${hours}h';
  if(hours>0)return '${hours}h ${mins}m';
  return '${mins}m';
}
String capacityLabel(int? bytes) {
  if(bytes==null||bytes<0)return '—';
  if(bytes>=1099511627776)return '${(bytes/1099511627776).toStringAsFixed(1)} TiB';
  if(bytes>=1073741824)return '${(bytes/1073741824).toStringAsFixed(1)} GiB';
  return '${(bytes/1048576).toStringAsFixed(0)} MiB';
}

class ServerCard extends StatelessWidget {
  const ServerCard({super.key, required this.server, this.onRemove, this.onOpen, this.onEdit,this.onTerminal,this.compact=false});
  final Server server;
  final VoidCallback? onRemove, onOpen, onEdit,onTerminal;
  final bool compact;
  String rate(double? v) => v == null ? '—' : v >= 1048576 ? '${(v / 1048576).toStringAsFixed(1)} MiB/s' : '${(v / 1024).toStringAsFixed(1)} KiB/s';
  @override
  Widget build(BuildContext context) {
    final s=server,m=s.sample;
    final dark=Theme.of(context).brightness==Brightness.dark;
    final scheme=Theme.of(context).colorScheme;
    final blue=dark?accent:const Color(0xff268dce);
    final muted=dark?const Color(0xffa8b6c7):const Color(0xff506477);
    final stateColor=dark?const Color(0xfff08080):const Color(0xffc84f55);
    return Card(
      elevation:dark?3:2,
      color:dark?null:Colors.white,
      surfaceTintColor:Colors.transparent,
      shadowColor:dark?const Color(0x8854b9ff):const Color(0x35536c88),
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18),side:BorderSide(color:dark?const Color(0xff426580):const Color(0xffb8cddd))),
      clipBehavior:Clip.antiAlias,
      child:InkWell(onTap:onOpen,child:Container(
        decoration:BoxDecoration(gradient:overviewGradient(Theme.of(context).brightness,m!=null?OverviewTint.blue:OverviewTint.orange)), 
        padding:compact?const EdgeInsets.fromLTRB(12,8,12,10):const EdgeInsets.fromLTRB(16,12,16,12),
        child:Column(mainAxisSize:compact?MainAxisSize.min:MainAxisSize.max,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            Icon(Icons.dns_rounded,color:blue,size:22),const SizedBox(width:8),
            Expanded(child:Text(s.name,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:17,fontWeight:FontWeight.w700))),
            ServerStatusDot(status:serverConnection(online:m!=null,failed:s.error!=null)),
            if(onTerminal!=null)IconButton(tooltip:'Open terminal',onPressed:onTerminal,icon:const Icon(Icons.terminal,size:18),visualDensity:VisualDensity.compact),
            PopupMenuButton<String>(enabled:onRemove!=null||onEdit!=null,onSelected:(v){if(v=='edit')onEdit?.call();if(v=='remove')onRemove?.call();},itemBuilder:(_)=>[
              if(onEdit!=null)const PopupMenuItem(value:'edit',child:Text('Edit profile')),
              if(onRemove!=null)const PopupMenuItem(value:'remove',child:Text('Remove profile')),
            ]),
          ]),
          Row(children:[
            Expanded(child:Text('${s.user}@${s.host}:${s.port}${s.group.isEmpty?'':' • ${s.group}'}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:11))),
            const SizedBox(width:8),
            Tooltip(message:'Uptime since last boot',child:Row(mainAxisSize:MainAxisSize.min,children:[
              Icon(Icons.schedule,size:14,color:muted),const SizedBox(width:4),
              Text('Uptime · ${compactUptime(m?.uptime)}',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w600)),
            ])),
          ]),
          const SizedBox(height:9),Divider(height:1,color:scheme.outlineVariant.withAlpha(130)),const SizedBox(height:9),
          Row(children:[
            Expanded(child:ResourceRing(label:'CPU',value:s.cpu,caption:cpuCoreLabel(m?.cpuCores),compact:compact)),
            Expanded(child:ResourceRing(label:'Memory',value:m?.ram,caption:capacityLabel(m?.ramTotal),compact:compact)),
            Expanded(child:ResourceRing(label:'Disk',value:m?.disk,caption:capacityLabel(m?.diskTotal),compact:compact)),
          ]),
          if(s.error!=null)Padding(padding:const EdgeInsets.only(top:10,bottom:8),child:Row(children:[Icon(Icons.error_outline,size:13,color:stateColor),const SizedBox(width:4),Expanded(child:Tooltip(message:s.error!,child:Text(s.error!,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:stateColor,fontSize:11))))])),
          if(!compact)const Spacer(),
          if(compact)const SizedBox(height:10),
          SizedBox(height:compact?22:25,width:double.infinity,child:CustomPaint(painter:Sparkline(s.history.toList(),color:blue,fill:!dark))),
          const SizedBox(height:6),
          Row(children:[
            Expanded(child:Text('↓ ${rate(m?.rate(s.previous,false))}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11,color:muted))),
            Expanded(child:Text('↑ ${rate(m?.rate(s.previous,true))}',maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:TextStyle(fontSize:11,color:muted))),
          ]),
        ]),
      )),
    );
  }
}

class ResourceRing extends StatelessWidget {
  const ResourceRing({super.key,required this.label,required this.value,this.caption,this.compact=false});
  final String label;
  final double? value;
  final String? caption;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final theme=Theme.of(context),dark=theme.brightness==Brightness.dark;
    final valid=value!=null&&value!.isFinite;
    final color=resourceColor(value,theme.brightness);
    final textColor=dark?color:!valid?const Color(0xff64748b):value!>=90?const Color(0xffb62430):value!>=70?const Color(0xff9b5705):const Color(0xff087a52);
    final progress=valid?(value!/100).clamp(0.0,1.0).toDouble():0.0;
    return LayoutBuilder(builder:(context,c){
      final size=math.min(compact?52.0:72.0,math.max(36.0,c.maxWidth-12));
      return Column(mainAxisSize:MainAxisSize.min,children:[
        Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:compact?11:12,fontWeight:compact?FontWeight.w500:FontWeight.w600,color:theme.colorScheme.onSurface)),
        SizedBox(height:compact?12:14),
        SizedBox.square(dimension:size,child:Stack(alignment:Alignment.center,children:[
          Positioned.fill(child:CircularProgressIndicator(value:progress,strokeWidth:compact?5:6,strokeCap:StrokeCap.round,color:color,backgroundColor:color.withAlpha(dark?37:42),trackGap:0)),
          Padding(padding:const EdgeInsets.all(9),child:FittedBox(fit:BoxFit.scaleDown,child:Text(valid?'${value!.toStringAsFixed(1)}%':'—',style:TextStyle(fontSize:compact?12:14,fontWeight:FontWeight.w700,color:textColor)))),
        ])),
        SizedBox(height:compact?9:6),
        Text(caption??'Utilization',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:10,color:dark?const Color(0xffa8b6c7):const Color(0xff546779))),
      ]);
    });
  }
}
class Sparkline extends CustomPainter {
  Sparkline(this.values,{this.color=accent,this.fill=false});
  final List<double> values;
  final Color color;
  final bool fill;
  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final line = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i * size.width / (values.length - 1), y = size.height * (1 - values[i] / 100);
      if (i == 0) { line.moveTo(x, y); } else { line.lineTo(x, y); }
    }
    if(fill){
      final area=Path.from(line)..lineTo(size.width,size.height)..lineTo(0,size.height)..close();
      canvas.drawPath(area,Paint()..shader=LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[color.withAlpha(40),color.withAlpha(0)]).createShader(Offset.zero & size));
    }
    canvas.drawPath(line, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2..strokeCap = StrokeCap.round);
  }
  @override
  bool shouldRepaint(covariant Sparkline oldDelegate) => true;
}

class AddServerDialog extends StatefulWidget {
  const AddServerDialog({super.key,this.existing,this.groups=const []});
  final Server? existing;
  final List<String> groups;
  @override
  State<AddServerDialog> createState() => _AddServerDialogState();
}
class _AddServerDialogState extends State<AddServerDialog> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), host = TextEditingController(), port = TextEditingController(text: '22'),
    user = TextEditingController(text: 'root'), password = TextEditingController(), group = TextEditingController(), key = TextEditingController(), passphrase = TextEditingController();
  bool keyAuth = false;
  bool showPassword=false,showPassphrase=false;
  @override
  void initState() { super.initState(); final s = widget.existing; if (s != null) { name.text = s.name; host.text = s.host; port.text = s.port.toString(); user.text = s.user; password.text = s.password; group.text = s.group; key.text = s.privateKey; passphrase.text = s.passphrase; keyAuth = s.privateKey.isNotEmpty; } }
  @override
  void dispose() {
    for (final c in [name, host, port, user, password, group, key, passphrase]) { c.dispose(); }
    super.dispose();
  }
  Widget field(String label, TextEditingController c, {bool secret = false, String? Function(String?)? validate}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12), child: TextFormField(controller: c, obscureText: secret&&!(c==password?showPassword:showPassphrase),
      autocorrect:!secret,enableSuggestions:!secret,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(),suffixIcon:secret?IconButton(
        tooltip:(c==password?showPassword:showPassphrase)?'Hide password':'Show password',
        icon:Icon((c==password?showPassword:showPassphrase)?Icons.visibility_off_outlined:Icons.visibility_outlined),
        onPressed:()=>setState((){if(c==password){showPassword=!showPassword;}else{showPassphrase=!showPassphrase;}})):null),
      validator: validate ?? (v) => v == null || v.trim().isEmpty ? 'Required' : null));
  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Connect a server'),
    content: SizedBox(width: 410, child: Form(key: form, child: SingleChildScrollView(child: Column(children: [
      field('Display name', name), field('Host / IP address', host),
      field('SSH port', port, validate: (v) { final n = int.tryParse(v ?? ''); return n == null || n < 1 || n > 65535 ? 'Invalid port' : null; }),
      field('Username', user),
      Padding(padding:const EdgeInsets.only(bottom:12),child:Row(children:[const Expanded(child:Text('Group (optional)')),AnchoredSelect<String>(label:group.text.isEmpty?'No group':group.text,width:205,icon:Icons.folder_outlined,
        options:[for(final g in {'',...widget.groups,group.text})SelectOption(g,g.isEmpty?'No group':g,icon:g==group.text?Icons.check:Icons.folder_outlined)],
        onSelected:(v)=>setState(()=>group.text=v))])),

      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('SSH private key authentication'), value: keyAuth, onChanged: (v) => setState(() => keyAuth = v)),
      if (keyAuth) ...[
        TextFormField(controller: key, minLines: 4, maxLines: 6, decoration: const InputDecoration(labelText: 'Private key (PEM / OpenSSH)', border: OutlineInputBorder()), validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null),
        const SizedBox(height: 12), field('Key passphrase (optional)', passphrase, secret: true, validate: (_) => null),
      ] else field('Password', password, secret: true),
      const Text('Credentials are stored locally using secure storage.', style: TextStyle(fontSize: 12, color: Colors.grey)),
    ])))),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () {
        if (!form.currentState!.validate()) return;
        Navigator.pop(context, Server(id: widget.existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), name: name.text.trim(),
          host: host.text.trim(), port: int.parse(port.text), user: user.text.trim(), password: keyAuth ? '' : password.text, group: group.text.trim(), privateKey: keyAuth ? key.text.trim() : '', passphrase: keyAuth ? passphrase.text : ''));
      }, child: const Text('Save & connect'))]);
}
