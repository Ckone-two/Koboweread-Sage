package com.kobo.lab.smoke;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.util.HashMap;
import java.util.Map;
/** A real minimal HOME destination for the lifecycle experiment. With the
 * resident marker present it is the resident launcher: it opens WeRead and
 * asks the host to hand the screen back to KOReader or to stop Android. */
public class HomeActivity extends Activity {
 private static final File RESIDENT=new File("/data/local/tmp/kobo-resident/enabled");
 private static final File VERIFIED=new File("/data/local/tmp/kobo-resident/weread-verified");
 // Written by the host from the first (verified) WeRead launch of a residency
 // until WeRead is displayed, e.g. the prewarm right after this launcher
 // appears (~20 s).
 private static final File STARTING=new File("/data/local/tmp/kobo-resident/weread-starting");
 private static final String STARTING_TEXT="正在打开微信读书，完成后自动打开。";
 private static final String STARTING_PAUSED_TEXT="正在打开微信读书，请稍候。";
 private boolean openPending,homeResumed;
 private final Handler handler=new Handler();
 // Press feedback: a pressed button turns black (white text) until its action
 // finishes, the launcher is shown again, or 3 s pass without a result. A
 // short flash could be missed by the e-ink refresh, so the state is held.
 private final java.util.List<TextView> buttons=new java.util.ArrayList<TextView>();
 private TextView openButton, accelerationStatus;
 private void look(TextView b,boolean pressed){
  if(b==null)return;
  if(tocShown&&b==openButton){b.setBackgroundColor(pressed?0xFF5A5A5A:INK);b.setTextColor(Color.WHITE);return;}
  GradientDrawable frame=new GradientDrawable();frame.setColor(pressed?Color.BLACK:Color.WHITE);frame.setStroke(4,Color.BLACK);frame.setCornerRadius(12);
  b.setBackground(frame);b.setTextColor(pressed?Color.WHITE:Color.BLACK);
 }
 private boolean scheduled,launched,leftHome,resident;
 private TextView status;
 // PanelActivity (2026-12-10): the control panel alone, in a translucent
 // window over the book; closing it finishes it and the book is in front.
 protected boolean panelOnly(){return false;}
 @Override public void onCreate(Bundle state){
  setTheme(android.R.style.Theme_Material_Light_NoActionBar);super.onCreate(state);
  if(panelOnly()){
   getWindow().setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(Color.TRANSPARENT));
   getWindow().setFormat(android.graphics.PixelFormat.TRANSLUCENT);getWindow().setWindowAnimations(0);
   resident=true;if(netPromptRequested())promptLayout();else panelLayout();System.out.println("APK_PANEL_ONCREATE");return;
  }
  resident=RESIDENT.isFile();
  if(resident){residentLayout();System.out.println("APK_HOME_ONCREATE resident=1");return;}
  LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(Color.WHITE);root.setPadding(32,48,32,32);
  TextView title=new TextView(this);title.setText("Android 实验主页");title.setTextSize(26);title.setTextColor(Color.BLACK);root.addView(title);
  status=new TextView(this);status.setText("准备启动测试 APK Activity…\n\n微信读书尚未启动。");status.setTextSize(20);status.setTextColor(Color.BLACK);root.addView(status);setContentView(root);
  System.out.println("APK_HOME_ONCREATE");
 }
 // Text scale: 1 on the home and settings pages, smaller in the control panel.
 private float ui=1f;
 private TextView button(LinearLayout parent,String text,View.OnClickListener click){
  final TextView b=new TextView(this);b.setText(text);b.setTextSize(24*ui);b.setGravity(Gravity.CENTER);b.setPadding(24,(int)(40*ui),24,(int)(40*ui));
  look(b,false);
  final View.OnClickListener action=click;
  b.setClickable(true);b.setOnClickListener(new View.OnClickListener(){public void onClick(View v){
   look(b,true);action.onClick(v);
   handler.postDelayed(new Runnable(){public void run(){if(b!=openButton||!openPending)look(b,false);}},3000);
  }});
  buttons.add(b);
  LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,LinearLayout.LayoutParams.WRAP_CONTENT);p.topMargin=(int)(40*ui);parent.addView(b,p);return b;
 }
 // Home page (2026-12-10, after the design board "启动器"): a table of
 // contents. Top line, title, the black 继续阅读 bar, then numbered rows
 // with dotted leaders and their current value; all on the board's 720
 // grid scaled to the screen.
 private boolean tocShown,panelFromHome;private TextView homeClock,lightValue;private long tocShutdownArmed;
 private final class Leader extends View{
  final android.graphics.Paint p=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
  Leader(){super(HomeActivity.this);p.setColor(MID);}
  @Override protected void onDraw(android.graphics.Canvas c){
   float r=Math.max(1,px(1.2f)),step=px(6),y=getHeight()-px(20);
   for(float x=r;x<getWidth()-r;x+=step)c.drawCircle(x,y,r,p);
  }
 }
 private TextView tocRow(LinearLayout root,String no,String title,String value,View.OnClickListener click){
  LinearLayout r=new LinearLayout(this);r.setOrientation(LinearLayout.HORIZONTAL);r.setGravity(Gravity.CENTER_VERTICAL);r.setPadding(px(4),0,px(4),0);
  TextView n=label(no,18,android.graphics.Typeface.SERIF,MID);r.addView(n,new LinearLayout.LayoutParams(px(42),LinearLayout.LayoutParams.WRAP_CONTENT));
  r.addView(label(title,22,SERIF,INK));
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.MATCH_PARENT,1);lp.leftMargin=px(14);lp.rightMargin=px(14);r.addView(new Leader(),lp);
  TextView v=label(value,14,MONO,INK);r.addView(v);
  r.setClickable(true);r.setOnClickListener(click);
  root.addView(r,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,px(64)));
  root.addView(hair(false,1));return v;
 }
 private void residentLayout(){
  tuningShown=false;panelShown=false;tocShown=true;panelFromHome=false;ui=1f;buttons.clear();tocShutdownArmed=0;wifiButton=null;
  k=getResources().getDisplayMetrics().widthPixels/720f;
  ScrollView screen=new ScrollView(this);screen.setBackgroundColor(Color.WHITE);screen.setFillViewport(true);
  LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setPadding(px(56),px(40),px(56),px(32));
  screen.addView(root,new ScrollView.LayoutParams(ScrollView.LayoutParams.MATCH_PARENT,ScrollView.LayoutParams.MATCH_PARENT));
  // Top line.
  LinearLayout top=new LinearLayout(this);top.setOrientation(LinearLayout.HORIZONTAL);top.setPadding(0,0,0,px(10));
  TextView brand=label("WEREAD / KOBO SAGE",13,MONO,INK);brand.setLetterSpacing(0.08f);top.addView(brand,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));
  homeClock=label("",13,MONO,INK);homeClock.setLetterSpacing(0.08f);top.addView(homeClock);
  battery=label("",13,MONO,INK);battery.setLetterSpacing(0.08f);batteryShown=null;top.addView(battery);
  root.addView(top);root.addView(hair(false,2));
  // Title and state.
  TextView h1=label("微信读书",52,SERIF,INK);h1.setLetterSpacing(0.06f);h1.setPadding(0,px(36),0,px(8));root.addView(h1);
  status=label("",17,android.graphics.Typeface.SERIF,MID);root.addView(status);
  // 继续阅读: the black bar (label left, arrow right).
  android.widget.FrameLayout go=new android.widget.FrameLayout(this);
  openButton=label("打开微信读书",28,SERIF,Color.WHITE);openButton.setLetterSpacing(0.1f);openButton.setGravity(Gravity.CENTER_VERTICAL);openButton.setPadding(px(28),0,px(28),0);
  openButton.setClickable(true);openButton.setOnClickListener(new View.OnClickListener(){public void onClick(View v){look(openButton,true);openWeRead();}});
  go.addView(openButton,new android.widget.FrameLayout.LayoutParams(android.widget.FrameLayout.LayoutParams.MATCH_PARENT,android.widget.FrameLayout.LayoutParams.MATCH_PARENT));
  TextView arrow=label("→",26,MONO,Color.WHITE);arrow.setPadding(0,0,px(28),0);
  go.addView(arrow,new android.widget.FrameLayout.LayoutParams(android.widget.FrameLayout.LayoutParams.WRAP_CONTENT,android.widget.FrameLayout.LayoutParams.WRAP_CONTENT,Gravity.END|Gravity.CENTER_VERTICAL));
  LinearLayout.LayoutParams gp=new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,px(84));gp.topMargin=px(36);root.addView(go,gp);
  look(openButton,false);
  // Contents.
  TextView toc=label("目　录",12,MONO,MID);toc.setLetterSpacing(0.2f);toc.setPadding(0,px(40),0,px(6));root.addView(toc);root.addView(hair(false,2));
  wifiButton=tocRow(root,"一","网络","Wi-Fi",new View.OnClickListener(){public void onClick(View v){wifiToggle();}});wifiShown=null;
  lightValue=tocRow(root,"二","前光与色温","—",new View.OnClickListener(){public void onClick(View v){panelLayout();panelFromHome=true;}});
  accelerationStatus=tocRow(root,"三","阅读优化","—",new View.OnClickListener(){public void onClick(View v){tuningLayout();}});
  tocRow(root,"四","返回 KOReader","Android 留在后台",new View.OnClickListener(){public void onClick(View v){request("background","正在返回 KOReader…");}});
  final TextView[] off=new TextView[1];
  off[0]=tocRow(root,"五","关闭 Android","点两次确认",new View.OnClickListener(){public void onClick(View v){
   long now=android.os.SystemClock.uptimeMillis();
   if(now-tocShutdownArmed>5000){tocShutdownArmed=now;off[0].setText("再点一次关闭");return;}
   request("shutdown","正在关闭 Android…");}});
  tocRow(root,"六","说明","手势",new View.OnClickListener(){public void onClick(View v){
   new android.app.AlertDialog.Builder(HomeActivity.this).setTitle("手势").setMessage(
    "从屏幕顶端往下滑：打开控制面板（Wi-Fi、前光、全屏刷新、休眠）。\n\n右边缘上下滑：调亮度；左边缘上下滑：调色温。\n\n按住翻页键 1 秒：全屏刷新。\n\n双键按住 2 秒后松手：回到这个主页。\n\n短按电源键：休眠；长按：回到 KOReader。")
    .setPositiveButton("知道了",null).show();}});
  View rest=new View(this);root.addView(rest,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,0,1));
  root.addView(hair(false,1));
  TextView foot=label("非官方移植，免费分发，与腾讯及乐天 Kobo 无关。使用第三方客户端登录账号存在风险。",12,android.graphics.Typeface.DEFAULT,MID);
  foot.setPadding(0,px(10),0,0);foot.setLineSpacing(0,1.4f);root.addView(foot);
  setContentView(screen);
 }
 private void residentStatus(){
  boolean starting=STARTING.isFile();
  boolean ready=VERIFIED.isFile();
  status.setText(openPending?"正在返回微信读书…":starting?STARTING_TEXT:ready?"微信读书已就绪":"Android 已就绪");
  String destination=readLine(new File("/data/local/tmp/kobo-resident/return-destination"));
  openButton.setText(openPending?"正在返回…":starting?"正在打开微信读书…":ready&&"3".equals(destination)?"继续阅读":
   ready&&"2".equals(destination)?"返回书架":"打开微信读书");
  openButton.setEnabled(!starting&&!openPending);
  Map<String,String> tuning=readTuning(TUNING);
  if(tocShown){
   String d=tuning==null?null:tuning.get("display");
   accelerationStatus.setText(("classic".equals(d)?"标准":"reagl".equals(d)?"REAGL":"reagl-text".equals(d)?"REAGL+":"—")
    +(tuning!=null&&tuning.containsKey("idle-suspend-seconds")?" · 休眠 "+(idleSeconds(tuning)/60)+" min":""));
   Map<String,String> fl=readTuning(FRONTLIGHT);
   int w=fl==null?-1:lightRead(fl,"white",LIGHT_MAX[0]),c=fl==null?-1:lightRead(fl,"warmth",LIGHT_MAX[1]);
   lightValue.setText(w<0?"—":"亮度 "+w+" · 色温 "+c);
   java.util.Calendar cal=java.util.Calendar.getInstance();
   homeClock.setText(String.format(java.util.Locale.ROOT,"%02d:%02d · ",cal.get(java.util.Calendar.HOUR_OF_DAY),cal.get(java.util.Calendar.MINUTE)));
  }else accelerationStatus.setText(accelerationText(tuning));
  lightRefresh();batteryRefresh();wifiRefresh();
  handler.removeCallbacks(startupStatus);
  if(starting&&homeResumed)handler.postDelayed(startupStatus,1000);
 }
 private final Runnable startupStatus=new Runnable(){public void run(){
  if(homeResumed&&!tuningShown&&!panelShown)residentStatus();
 }};
 private static String accelerationText(Map<String,String> tuning){
  if(tuning==null)return "加速状态暂未就绪";
  String state=tuning.get("acceleration"), compile=tuning.get("compile");
  boolean failed=compile!=null&&!compile.startsWith("none")&&!compile.startsWith("0 ");
  if("active".equals(state)){
   if(failed)return "上次编译未完成，已有加速文件正在使用";
   String[] fields=compile==null?new String[0]:compile.split(" ");
   return "加速文件已加载"+(fields.length>=4?" · "+fields[3].replace('_',' '):"");
  }
  if("invalid".equals(state))return "加速文件校验失败，可重新编译";
  if("inactive".equals(state))return "加速文件本次未加载";
  if("missing".equals(state))return failed?"上次编译未完成，可重新编译":"尚未编译加速文件";
  return "加速状态暂不可用";
 }
 // Frontlight (Kobo Sage, 2026-12-05, M5 5): brightness 0-100 and warmth 0-10
 // (higher = warmer) on the home page. The host writes the current hardware
 // values to FRONTLIGHT (only where it can set them, so no file: no bars) and
 // takes "light-<white>-<warmth>" requests: the bar's value is sent when the
 // finger is lifted, - / + step at once. Only the latest wanted value is sent.
 private static final File FRONTLIGHT=new File("/data/local/tmp/kobo-resident/frontlight");
 private static final int[] LIGHT_MAX={100,10};
 private static final String[] LIGHT_NAMES={"亮度","色温"};
 private final int[] lightWant={-1,-1};
 private String lightSent;
 private final SeekBar[] lightBars=new SeekBar[2];
 private final TextView[] lightValues=new TextView[2];
 private static int lightRead(Map<String,String> m,String key,int max){
  try{int v=Integer.parseInt(m.get(key).trim());return v<0?0:v>max?max:v;}catch(Exception error){return -1;}
 }
 private String lightText(int i,int v){
  if(panelShown)return ""+v;
  if(i==0)return v==0?"关":v+"";
  return v==0?"冷":v==LIGHT_MAX[1]?"最暖":v+"";
 }
 private TextView lightStep(LinearLayout row,String label,final int i,final int delta){
  final TextView b=new TextView(this);b.setText(label);b.setTextSize(ui<1?15:26);b.setGravity(Gravity.CENTER);b.setPadding(0,ui<1?4:8,0,ui<1?4:8);look(b,false);
  b.setClickable(true);b.setOnClickListener(new View.OnClickListener(){public void onClick(View v){
   if(lightWant[i]<0)return;
   // Brightness: steps of 1 up to 10 (low light matters most at night), then 5.
   int w=lightWant[i],n;
   if(i==1||(delta>0?w<10:w<=10))n=w+delta;
   else n=delta>0?(w/5+1)*5:((w+4)/5-1)*5;
   if(n<0)n=0;if(n>LIGHT_MAX[i])n=LIGHT_MAX[i];
   lightWant[i]=n;lightBars[i].setProgress(n);lightValues[i].setText(lightText(i,n));lightSend();
  }});
  LinearLayout.LayoutParams p=new LinearLayout.LayoutParams((int)(140*(ui<1?0.6f:1)),LinearLayout.LayoutParams.WRAP_CONTENT);row.addView(b,p);return b;
 }
 private void lightRows(LinearLayout root){
  java.util.Arrays.fill(lightBars,null);java.util.Arrays.fill(lightValues,null);
  Map<String,String> cur=readTuning(FRONTLIGHT);if(cur==null)return;
  lightWant[0]=lightRead(cur,"white",LIGHT_MAX[0]);lightWant[1]=lightRead(cur,"warmth",LIGHT_MAX[1]);
  if(lightWant[0]<0||lightWant[1]<0)return;
  lightSent=lightWant[0]+"-"+lightWant[1];
  for(int i=0;i<2;i++){final int k=i;
   LinearLayout head=new LinearLayout(this);head.setOrientation(LinearLayout.HORIZONTAL);head.setPadding(0,(int)((i==0?36:20)*ui),0,8);
   TextView name=new TextView(this);name.setText(LIGHT_NAMES[i]);name.setTextSize(20*ui);name.setTextColor(Color.BLACK);
   head.addView(name,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));
   lightValues[i]=new TextView(this);lightValues[i].setTextSize(20*ui);lightValues[i].setTextColor(Color.BLACK);lightValues[i].setText(lightText(i,lightWant[i]));
   head.addView(lightValues[i]);root.addView(head);
   LinearLayout row=new LinearLayout(this);row.setOrientation(LinearLayout.HORIZONTAL);row.setGravity(Gravity.CENTER_VERTICAL);
   lightStep(row,"−",i,-1);
   SeekBar bar=new SeekBar(this);bar.setMax(LIGHT_MAX[i]);bar.setProgress(lightWant[i]);bar.setPadding(48,(int)(40*ui),48,(int)(40*ui));
   android.content.res.ColorStateList black=android.content.res.ColorStateList.valueOf(Color.BLACK);
   bar.setProgressTintList(black);bar.setThumbTintList(black);bar.setProgressBackgroundTintList(android.content.res.ColorStateList.valueOf(Color.GRAY));
   bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
    public void onProgressChanged(SeekBar b,int v,boolean user){if(user){lightWant[k]=v;lightValues[k].setText(lightText(k,v));}}
    public void onStartTrackingTouch(SeekBar b){}
    public void onStopTrackingTouch(SeekBar b){lightWant[k]=b.getProgress();lightValues[k].setText(lightText(k,lightWant[k]));lightSend();}
   });
   lightBars[i]=bar;row.addView(bar,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));
   lightStep(row,"＋",i,1);
   root.addView(row);
  }
  text(root,"也可以在屏幕右边缘上下滑调亮度，左边缘上下滑调色温。",15*ui,8).setTextColor(0xFF333333);
 }
 // Back on the home page: show what the hardware has now (edge swipes, KOReader).
 private void lightRefresh(){
  if(lightBars[0]==null)return;
  // A value still on its way to the host is not overwritten by the old one.
  if(!(lightWant[0]+"-"+lightWant[1]).equals(lightSent)||new File(getFilesDir(),"resident-request").exists())return;
  Map<String,String> cur=readTuning(FRONTLIGHT);if(cur==null)return;
  for(int i=0;i<2;i++){int v=lightRead(cur,i==0?"white":"warmth",LIGHT_MAX[i]);if(v<0)continue;lightWant[i]=v;lightBars[i].setProgress(v);lightValues[i].setText(lightText(i,v));}
  lightSent=lightWant[0]+"-"+lightWant[1];
 }
 // Battery (Kobo Sage, 2026-12-05): the host keeps BATTERY current (level and
 // status from the Kobo's own battery); refreshed on return and every 30 s
 // while the home page is shown. No file (not a Sage): no line.
 private static final File BATTERY=new File("/data/local/tmp/kobo-resident/battery");
 // Wi-Fi switch (Kobo Sage, 2026-12-07): the host keeps WIFI_STATE (on / busy /
 // off) current; wifi-off / wifi-on run KOReader's own Wi-Fi scripts there.
 // Off saves power and lets the system stand by between page turns.
 private static final File WIFI_STATE=new File("/data/local/tmp/kobo-resident/wifi");
 private TextView wifiButton;private String wifiShown;private int wifiPolls;
 private void wifiRefresh(){
  if(panelShown&&wifiOn!=null){panelWifi();return;}
  if(wifiButton==null)return;
  String w=readLine(WIFI_STATE);
  String text=tocShown?("on".equals(w)?"Wi-Fi 开启":"off".equals(w)?"已关闭 · 省电":"busy".equals(w)?"正在连接…":"—"):panelShown?("on".equals(w)?"Wi-Fi 开 · 点按关":"off".equals(w)?"Wi-Fi 关 · 点按开":"busy".equals(w)?"Wi-Fi 连接中…":"Wi-Fi"):"on".equals(w)?"Wi-Fi：已开启（点按关闭，更省电）":"off".equals(w)?"Wi-Fi：已关闭（点按开启）":"busy".equals(w)?"Wi-Fi：正在连接…（点按关闭）":"Wi-Fi";
  if(!text.equals(wifiShown)){wifiShown=text;wifiButton.setText(text);}
 }
 private void wifiToggle(){
  String w=readLine(WIFI_STATE);
  boolean off="off".equals(w);
  if(!request(off?"wifi-on":"wifi-off",off?"正在开启 Wi-Fi…":"正在关闭 Wi-Fi…"))return;
  wifiPolls=30;handler.removeCallbacks(wifiPoll);handler.postDelayed(wifiPoll,1000);
 }
 private final Runnable wifiPoll=new Runnable(){public void run(){
  if(!homeResumed||tuningShown)return;
  wifiRefresh();if(--wifiPolls>0)handler.postDelayed(this,1000);
 }};
 private TextView battery;private String batteryShown;
 private void batteryRefresh(){
  if(battery==null)return;
  Map<String,String> b=readTuning(BATTERY);
  String text="";
  if(b!=null&&b.get("capacity")!=null){
   String s=b.get("status")==null?"":b.get("status");
   if(tocShown)text="BAT "+b.get("capacity")+"%"+("Charging".equals(s)?" +":"");else
   if(panelShown)text="BAT  "+b.get("capacity")+"%  "+("Charging".equals(s)?"充电":"Full".equals(s)?"已满":"放电");else
   text="电量 "+b.get("capacity")+"%"+("Charging".equals(s)?"，充电中":"Full".equals(s)?"，已充满":"Not charging".equals(s)?"，已接电源":"");
  }
  if(!text.equals(batteryShown)){batteryShown=text;battery.setText(text);battery.setVisibility(text.isEmpty()?View.GONE:View.VISIBLE);}
  handler.removeCallbacks(batteryTick);
  if(homeResumed&&!tuningShown)handler.postDelayed(batteryTick,30000);
 }
 private final Runnable batteryTick=new Runnable(){public void run(){if(homeResumed&&tocShown){residentStatus();return;}if(homeResumed&&!tuningShown)batteryRefresh();}};
 private void lightSend(){handler.removeCallbacks(lightSender);handler.post(lightSender);}
 private final Runnable lightSender=new Runnable(){public void run(){
  String w=lightWant[0]+"-"+lightWant[1];
  if(w.equals(lightSent)||lightWant[0]<0||lightWant[1]<0)return;
  File dir=getFilesDir(),pending=new File(dir,"resident-request.pending"),done=new File(dir,"resident-request");
  if(done.exists()){handler.postDelayed(this,300);return;}
  try{
   try(FileOutputStream out=new FileOutputStream(pending)){out.write(("light-"+w+"\n").getBytes("UTF-8"));}
   if(!pending.renameTo(done))throw new java.io.IOException("rename failed");
   lightSent=w;System.out.println("APK_RESIDENT_REQUEST kind=light-"+w);
  }catch(Exception error){pending.delete();if(status!=null)status.setText("无法调节前光："+error.getMessage());}
 }};
 // 阅读优化 (2026-11-11, docs/1.9.7版本.md "启动器：阅读优化"): WeRead tuning
 // switches, display profile, restart and odex compile. The host keeps the
 // current settings in TUNING (and what this session started with in
 // TUNING_START); one request "set-<y|n per TUNES>-<c|r|t>" carries the whole
 // wanted state, so only the latest wins. "restart" / "compile" end the
 // session; the host starts it again (compiling first) and WeRead reopens.
 private static final File TUNING=new File("/data/local/tmp/kobo-resident/tuning");
 private static final File TUNING_START=new File("/data/local/tmp/kobo-resident/tuning-start");
 private static final String[][] TUNES={
  {"syncthrottle","同步限频","书友想法、热门划线同一本书 12 小时更新一次"},
  {"markusers","热门划线用户缓存","同一次运行里再开同一本书更省电"},
  {"chapterprefetch","跳章预排版","停留 45 秒后排好前后 3 章，跳章更快"},
  {"bookprefetch","充电时整本预排版","接着电、停在一页 2 分钟后排完全书"},
  {"fontcache","字号缓存","翻页、退书更快"},
  {"skia","字形缓存 16 MB","新页快约 0.2 秒，多用最多约 14 MB 内存"},
  {"segdict","关书后释放分词词典","可用内存多约 20 MB"},
  {"seglow","分词进程低优先级","把 CPU 让给翻页"},
  {"poollow","后台任务低优先级","联网、写库让给翻页"},
  {"zram","内存压缩（zram）","相当于多约 30 MB 内存"},
  {"idle-suspend","超时自动休眠","电池供电时无操作达到所选时长后休眠，唤醒切回微信读书"},
  {"page-wipe","翻页效果","开启后，实体翻页键触发分区渐显"},
  {"aosp-pinyin","AOSP 离线拼音","启用已安装的拼音键盘，重启微信读书后生效"}};
 private static final String[][] DISPLAYS={{"classic","标准（原显示方式）","c"},{"reagl","REAGL（减少残影）","r"},{"reagl-text","REAGL＋文字增强","t"}};
 private static final int[] IDLE_MINUTES={1,3,5,10,15,30};
 private int wantIdle=300,startIdle=300;
 private TextView idleChoice;
 private boolean tuningShown,tuneLoaded,idleSupported;
 private final boolean[] want=new boolean[TUNES.length],started=new boolean[TUNES.length];
 private String wantDisplay="reagl-text",startDisplay="reagl-text",sentWord,actionWord,compileInfo="";
 private final TextView[] tuneBoxes=new TextView[TUNES.length],tuneNotes=new TextView[TUNES.length],displayBoxes=new TextView[DISPLAYS.length];
 private TextView tuneStatus,restartButton,compileButton;
 private long armedAt;private TextView armed;
// Control panel (Kobo Sage, 2026-12-10): a downward swipe from the top edge
 // while reading. The host writes a new open-panel marker and brings this
 // launcher up; the panel shows the clock, battery and Wi-Fi, the commands
 // (back to the book, a full refresh of it, suspend, back to KOReader), the
 // Wi-Fi switch, front light and warmth, 阅读优化 and closing Android.
 // First version: the whole screen (a launcher window is the input-checked
 // one); "收起" or Back returns to the book.
 private static final File OPEN_PANEL=new File("/data/local/tmp/kobo-resident/open-panel");
 private boolean panelShown;private TextView clock,panelInfo,shutdownCell;private long shutdownArmed;
 private boolean openPanelRequested(){
  String mark=readLine(OPEN_PANEL);if(mark==null)return false;
  File seen=new File(getFilesDir(),"open-panel.seen");
  if(mark.equals(readLine(seen)))return false;
  try(FileOutputStream out=new FileOutputStream(seen)){out.write((mark+"\n").getBytes("UTF-8"));}catch(Exception error){return false;}
  System.out.println("APK_RESIDENT_OPEN_PANEL");return true;
 }
 private static final android.graphics.Typeface SERIF=android.graphics.Typeface.create(android.graphics.Typeface.SERIF,android.graphics.Typeface.BOLD);
 private static void frame(View v,boolean dark){
  GradientDrawable f=new GradientDrawable();f.setColor(dark?Color.BLACK:Color.WHITE);f.setStroke(3,Color.BLACK);v.setBackground(f);
 }
 private void rule(LinearLayout parent,int px,int top){
  View v=new View(this);v.setBackgroundColor(Color.BLACK);
  LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,px);p.topMargin=top;parent.addView(v,p);
 }
 // ---- Control panel, drawn after the design board (docs: 设计稿 Main,
 // 2026-12-10): paper white, ink black, hairline rules, numbered commands,
 // § sections; sizes are the board's (720 wide) scaled to this screen.
 private float k=1f;
 private int px(float v){return Math.round(v*k);}
 private static final android.graphics.Typeface MONO=android.graphics.Typeface.MONOSPACE;
 private static final int INK=0xFF161616,MID=0xFF5A5A5A;
 private TextView label(String value,float size,android.graphics.Typeface face,int color){
  TextView t=new TextView(this);t.setText(value);t.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,size*k);t.setTypeface(face);t.setTextColor(color);t.setIncludeFontPadding(false);return t;
 }
 private GradientDrawable box(int fill,float stroke){GradientDrawable f=new GradientDrawable();f.setColor(fill);if(stroke>0)f.setStroke(Math.max(1,px(stroke)),INK);return f;}
 private View hair(boolean vertical,float w){View v=new View(this);v.setBackgroundColor(INK);v.setLayoutParams(vertical?new LinearLayout.LayoutParams(Math.max(1,px(w)),LinearLayout.LayoutParams.MATCH_PARENT):new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,Math.max(1,px(w))));return v;}
 private TextView[] cmdLabels=new TextView[4];
 // One numbered command (the four share one 1.5 px frame, 1 px between).
 private void command(LinearLayout row,int i,String text,final View.OnClickListener click){
  if(i>0)row.addView(hair(true,1));
  final LinearLayout c=new LinearLayout(this);c.setOrientation(LinearLayout.VERTICAL);c.setPadding(px(12),px(10),px(8),px(10));c.setBackgroundColor(Color.WHITE);
  final TextView n=label(String.format(java.util.Locale.ROOT,"%02d",i+1),12*1.0f,MONO,MID);c.addView(n);
  final TextView l=label(text,17,SERIF,INK);l.setPadding(0,px(8),0,0);c.addView(l);cmdLabels[i]=l;
  c.setClickable(true);c.setOnClickListener(new View.OnClickListener(){public void onClick(View v){
   c.setBackgroundColor(INK);n.setTextColor(Color.WHITE);l.setTextColor(Color.WHITE);click.onClick(v);
   handler.postDelayed(new Runnable(){public void run(){c.setBackgroundColor(Color.WHITE);n.setTextColor(MID);l.setTextColor(INK);}},3000);
  }});
  row.addView(c,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.MATCH_PARENT,1));
 }
 // A § section: rule above, 92 px heading column, content on the right.
 private LinearLayout section(LinearLayout root,String no,String title){
  root.addView(hair(false,1));
  LinearLayout r=new LinearLayout(this);r.setOrientation(LinearLayout.HORIZONTAL);r.setPadding(0,px(14),0,px(14));r.setGravity(Gravity.CENTER_VERTICAL);
  LinearLayout h=new LinearLayout(this);h.setOrientation(LinearLayout.VERTICAL);
  h.addView(label("§ "+no,12,MONO,MID));TextView t=label(title,17,SERIF,INK);t.setPadding(0,px(4),0,0);h.addView(t);
  r.addView(h,new LinearLayout.LayoutParams(px(92),LinearLayout.LayoutParams.WRAP_CONTENT));
  LinearLayout body=new LinearLayout(this);body.setOrientation(LinearLayout.VERTICAL);
  LinearLayout.LayoutParams bp=new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1);bp.leftMargin=px(16);r.addView(body,bp);
  root.addView(r);return body;
 }
 // A 44 px square − / + key.
 private TextView stepKey(LinearLayout row,String text,final int i,final int delta){
  TextView b=label(text,20,MONO,INK);b.setGravity(Gravity.CENTER);b.setBackground(box(Color.WHITE,1.5f));
  b.setClickable(true);b.setOnClickListener(new View.OnClickListener(){public void onClick(View v){
   if(lightWant[i]<0)return;
   int w=lightWant[i],n;
   if(i==1||(delta>0?w<10:w<=10))n=w+delta;else n=delta>0?(w/5+1)*5:((w+4)/5-1)*5;
   if(n<0)n=0;if(n>LIGHT_MAX[i])n=LIGHT_MAX[i];
   lightWant[i]=n;lightBars[i].setProgress(n);lightValues[i].setText(""+n);lightSend();
  }});
  LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(px(44),px(44));row.addView(b,p);return b;
 }
 // The design's meter: a framed 14 px track filled to the value, a scale
 // underneath. A SeekBar underneath for the touch handling.
 private final class Meter extends SeekBar{
  final String[] scale;final android.graphics.Paint ink=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
  Meter(String[] scale){super(HomeActivity.this);this.scale=scale;setThumb(null);setBackground(null);setPadding(0,0,0,0);setThumbOffset(0);setSplitTrack(false);setProgressDrawable(new android.graphics.drawable.ColorDrawable(0));}
  // The track is drawn here, not by a drawable: redraw on every change.
  @Override public synchronized void setProgress(int p){super.setProgress(p);invalidate();}
  @Override protected synchronized void onDraw(android.graphics.Canvas c){
   float w=getWidth(),top=px(14),h=px(14),line=Math.max(1,px(1.5f));
   ink.setStyle(android.graphics.Paint.Style.FILL);ink.setColor(INK);
   c.drawRect(0,top,w*getProgress()/Math.max(1,getMax()),top+h,ink);
   ink.setStyle(android.graphics.Paint.Style.STROKE);ink.setStrokeWidth(line);
   c.drawRect(line/2,top+line/2,w-line/2,top+h-line/2,ink);
   ink.setStyle(android.graphics.Paint.Style.FILL);ink.setColor(MID);ink.setTypeface(MONO);ink.setTextSize(10*k);
   for(int i=0;i<scale.length;i++){
    float tw=ink.measureText(scale[i]),x=scale.length==1?0:(w-tw)*i/(scale.length-1);
    c.drawText(scale[i],x,top+h+px(14),ink);
   }
  }
 }
 private void panelLight(LinearLayout root){
  java.util.Arrays.fill(lightBars,null);java.util.Arrays.fill(lightValues,null);
  Map<String,String> cur=readTuning(FRONTLIGHT);if(cur==null)return;
  lightWant[0]=lightRead(cur,"white",LIGHT_MAX[0]);lightWant[1]=lightRead(cur,"warmth",LIGHT_MAX[1]);
  if(lightWant[0]<0||lightWant[1]<0)return;
  lightSent=lightWant[0]+"-"+lightWant[1];
  String[][] scales={{"0","25","50","75","100"},{"冷 0","5","暖 10"}};
  for(int i=0;i<2;i++){final int k2=i;
   LinearLayout body=section(root,i==0?"2":"3",i==0?"前光":"色温");
   LinearLayout row=new LinearLayout(this);row.setOrientation(LinearLayout.HORIZONTAL);row.setGravity(Gravity.CENTER_VERTICAL);body.addView(row);
   stepKey(row,"−",i,-1);
   Meter bar=new Meter(scales[i]);bar.setMax(LIGHT_MAX[i]);bar.setProgress(lightWant[i]);
   bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
    public void onProgressChanged(SeekBar b,int v,boolean user){b.invalidate();if(user){lightWant[k2]=v;lightValues[k2].setText(""+v);}}
    public void onStartTrackingTouch(SeekBar b){}
    public void onStopTrackingTouch(SeekBar b){lightWant[k2]=b.getProgress();lightValues[k2].setText(""+lightWant[k2]);lightSend();}
   });
   lightBars[i]=bar;LinearLayout.LayoutParams mp=new LinearLayout.LayoutParams(0,px(44),1);mp.leftMargin=px(12);mp.rightMargin=px(12);row.addView(bar,mp);
   stepKey(row,"+",i,1);
   lightValues[i]=label(""+lightWant[i],22,MONO,INK);lightValues[i].setGravity(Gravity.END);
   row.addView(lightValues[i],new LinearLayout.LayoutParams(px(56),LinearLayout.LayoutParams.WRAP_CONTENT));
  }
 }
 private static String memAvailable(){
  try(java.io.BufferedReader r=new java.io.BufferedReader(new java.io.FileReader("/proc/meminfo"))){
   for(String line;(line=r.readLine())!=null;)if(line.startsWith("MemAvailable:")){String[] f=line.trim().split("\\s+");return (Long.parseLong(f[1])/1024)+" MB";}
  }catch(Exception error){}
  return "—";
 }
 private TextView wifiOn,wifiOff,netLine,memValue;
 private void panelWifi(){
  String w=readLine(WIFI_STATE);boolean on="on".equals(w),busy="busy".equals(w),off="off".equals(w);
  wifiOn.setText(busy?"正在连接…":"Wi-Fi 开启");
  wifiOn.setBackgroundColor(on||busy?INK:Color.WHITE);wifiOn.setTextColor(on||busy?Color.WHITE:INK);
  wifiOff.setBackgroundColor(off?INK:Color.WHITE);wifiOff.setTextColor(off?Color.WHITE:INK);
  netLine.setText("NET  "+(on?"已连接":busy?"连接中":off?"已关闭":"—"));
  // The request line is done once the switch reached its new state.
  if(status!=null){String t=status.getText().toString();if((on&&t.startsWith("正在开启 Wi-Fi"))||(off&&t.startsWith("正在关闭 Wi-Fi")))status.setText("");}
 }
 private TextView segment(LinearLayout seg,String text,View.OnClickListener click){
  if(seg.getChildCount()>0)seg.addView(hair(true,1));
  TextView b=label(text,16,android.graphics.Typeface.DEFAULT,INK);b.setGravity(Gravity.CENTER);b.setMinHeight(px(44));b.setBackgroundColor(Color.WHITE);
  b.setClickable(true);b.setOnClickListener(click);seg.addView(b,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.MATCH_PARENT,1));return b;
 }
 private TextView statusCell(LinearLayout grid,String name,String value){
  LinearLayout c=new LinearLayout(this);c.setOrientation(LinearLayout.VERTICAL);c.setPadding(px(10),0,px(10),0);
  c.addView(label(name,12,MONO,MID));TextView v=label(value,16,MONO,INK);v.setPadding(0,px(4),0,0);c.addView(v);
  grid.addView(c,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));grid.addView(hair(true,1));return v;
 }
  // ---- Network prompt (2026-12-14, step B): Wi-Fi is off to save power
 // (page-turn standby needs it off) and WeRead just failed to reach its
 // server after a tap, e.g. a book not yet downloaded. The host writes the
 // net-prompt marker (its /proc/uptime second) and asks the in-WeRead helper
 // for this panel window; a fresh, unseen marker shows this card instead of
 // the control panel. 连接 Wi-Fi: wifi-on, then "tap again" once connected.
 // 保持离线: the host does not ask again for 10 minutes.
 private static final File NET_PROMPT=new File("/data/local/tmp/kobo-resident/net-prompt");
 private boolean promptShown;private TextView promptConnect;private int promptPolls;
 private boolean netPromptRequested(){
  String mark=readLine(NET_PROMPT);if(mark==null)return false;
  double at;try{at=Double.parseDouble(mark.trim());}catch(NumberFormatException e){return false;}
  if(Math.abs(android.os.SystemClock.elapsedRealtime()/1000.0-at)>20)return false;
  File seen=new File(getFilesDir(),"net-prompt.seen");
  if(mark.equals(readLine(seen)))return false;
  try(FileOutputStream out=new FileOutputStream(seen)){out.write((mark+"\n").getBytes("UTF-8"));}catch(Exception error){return false;}
  System.out.println("APK_NET_PROMPT mark="+mark);return true;
 }
 private void promptLayout(){
  tocShown=false;tuningShown=false;panelShown=false;promptShown=true;buttons.clear();wifiButton=null;wifiOn=null;
  k=getResources().getDisplayMetrics().widthPixels/720f;
  LinearLayout screen=new LinearLayout(this);screen.setOrientation(LinearLayout.VERTICAL);screen.setBackgroundColor(Color.TRANSPARENT);
  screen.setPadding(px(40),px(150),px(40),0);
  LinearLayout card=new LinearLayout(this);card.setOrientation(LinearLayout.VERTICAL);card.setPadding(px(32),px(28),px(32),px(28));card.setBackground(box(Color.WHITE,2f));
  card.addView(label("需要联网",30,SERIF,INK));
  TextView body=label("为了省电，Wi-Fi 已自动关闭。刚才的操作要连网才能完成，比如打开还没下载的书。",17,android.graphics.Typeface.DEFAULT,INK);
  body.setPadding(0,px(16),0,0);body.setLineSpacing(px(6),1f);card.addView(body);
  LinearLayout row=new LinearLayout(this);row.setOrientation(LinearLayout.HORIZONTAL);row.setPadding(0,px(26),0,0);
  promptConnect=label("连接 Wi-Fi",20,SERIF,Color.WHITE);promptConnect.setGravity(Gravity.CENTER);promptConnect.setBackgroundColor(INK);promptConnect.setPadding(0,px(20),0,px(20));
  promptConnect.setOnClickListener(new View.OnClickListener(){public void onClick(View v){promptConnect();}});
  LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1);lp.rightMargin=px(16);row.addView(promptConnect,lp);
  TextView stay=label("保持离线",20,SERIF,INK);stay.setGravity(Gravity.CENTER);stay.setBackground(box(Color.WHITE,2f));stay.setPadding(0,px(20),0,px(20));
  stay.setOnClickListener(new View.OnClickListener(){public void onClick(View v){if(promptConnect.isEnabled()){request("netprompt-offline","");promptClose();}else promptClose();}});
  row.addView(stay,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));card.addView(row);
  status=label("",16,android.graphics.Typeface.DEFAULT,MID);status.setPadding(0,px(18),0,0);card.addView(status);
  screen.addView(card,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,LinearLayout.LayoutParams.WRAP_CONTENT));
  setContentView(screen);System.out.println("APK_NET_PROMPT_SHOWN");
 }
 private void promptConnect(){
  if(!promptConnect.isEnabled())return;
  if(!request("wifi-on","正在连接 Wi-Fi，大约 10 秒…"))return;
  promptConnect.setEnabled(false);promptConnect.setText("正在连接…");
  promptPolls=40;handler.removeCallbacks(promptPoll);handler.postDelayed(promptPoll,1000);
 }
 private final Runnable promptPoll=new Runnable(){public void run(){
  if(!promptShown)return;
  if("on".equals(readLine(WIFI_STATE))){
   promptConnect.setText("已连接");status.setText("已连接。请再点一次刚才的书或按钮。");System.out.println("APK_NET_PROMPT_CONNECTED");
   handler.postDelayed(new Runnable(){public void run(){promptClose();}},2500);return;
  }
  if(--promptPolls>0){handler.postDelayed(this,1000);return;}
  promptConnect.setText("连接 Wi-Fi");promptConnect.setEnabled(true);
  status.setText("没有连上。可以再试一次，或稍后在下拉面板里打开 Wi-Fi。");
 }};
 private void promptClose(){
  if(!promptShown)return;
  promptShown=false;handler.removeCallbacks(promptPoll);finish();overridePendingTransition(0,0);System.out.println("APK_NET_PROMPT_CLOSED");
 }
 private void panelLayout(){
  tocShown=false;promptShown=false;tuningShown=false;panelShown=true;ui=0.55f;buttons.clear();shutdownArmed=0;wifiButton=null;
  k=getResources().getDisplayMetrics().widthPixels/720f;
  LinearLayout screen=new LinearLayout(this);screen.setOrientation(LinearLayout.VERTICAL);screen.setBackgroundColor(panelOnly()?Color.TRANSPARENT:Color.WHITE);
  LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setPadding(px(32),px(22),px(32),0);root.setBackgroundColor(Color.WHITE);screen.addView(root);
  // Head: clock and date; battery and network, right aligned.
  LinearLayout head=new LinearLayout(this);head.setOrientation(LinearLayout.HORIZONTAL);head.setGravity(Gravity.BOTTOM);head.setPadding(0,0,0,px(14));
  LinearLayout left=new LinearLayout(this);left.setOrientation(LinearLayout.VERTICAL);
  clock=label("",40,MONO,INK);left.addView(clock);
  panelInfo=label("",15,SERIF,INK);panelInfo.setPadding(0,px(6),0,0);left.addView(panelInfo);
  head.addView(left,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));
  LinearLayout right=new LinearLayout(this);right.setOrientation(LinearLayout.VERTICAL);right.setGravity(Gravity.END);
  battery=label("",14,MONO,INK);battery.setGravity(Gravity.END);batteryShown=null;right.addView(battery);
  netLine=label("",14,MONO,INK);netLine.setGravity(Gravity.END);netLine.setPadding(0,px(6),0,0);right.addView(netLine);
  head.addView(right);root.addView(head);
  // Commands.
  LinearLayout cmds=new LinearLayout(this);cmds.setOrientation(LinearLayout.HORIZONTAL);int f=Math.max(1,px(1.5f));cmds.setPadding(f,f,f,f);cmds.setBackground(box(Color.WHITE,1.5f));
  command(cmds,0,"返回 KOReader",new View.OnClickListener(){public void onClick(View v){if(request("background","正在返回 KOReader…")&&panelOnly())panelClose();}});
  command(cmds,1,"全屏刷新",new View.OnClickListener(){public void onClick(View v){
   if(panelOnly()){if(request("refresh-after","正在全屏刷新…"))panelClose();return;}
   request(VERIFIED.isFile()?"panel-refresh":"resume-weread","正在返回书页并全刷…");}});
  command(cmds,2,"立即休眠",new View.OnClickListener(){public void onClick(View v){
   if(panelOnly()){if(request("suspend-after","正在休眠…"))panelClose();return;}
   request("panel-suspend","正在休眠…");}});
  command(cmds,3,"关闭 Android",new View.OnClickListener(){public void onClick(View v){
   long now=android.os.SystemClock.uptimeMillis();
   if(now-shutdownArmed>5000){shutdownArmed=now;cmdLabels[3].setText("再点确认");status.setText("5 秒内再点一次，关闭 Android。");return;}
   request("shutdown","正在关闭 Android…");
  }});
  root.addView(cmds,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,px(76)+2*f));
  status=label("",12,MONO,MID);status.setPadding(0,px(6),0,px(8));status.setMinHeight(px(14));root.addView(status);
  // § 1 network.
  LinearLayout net=section(root,"1","网络");
  LinearLayout seg=new LinearLayout(this);seg.setOrientation(LinearLayout.HORIZONTAL);seg.setPadding(f,f,f,f);seg.setBackground(box(Color.WHITE,1.5f));
  wifiOn=segment(seg,"Wi-Fi 开启",new View.OnClickListener(){public void onClick(View v){if("off".equals(readLine(WIFI_STATE)))wifiToggle();}});
  wifiOff=segment(seg,"关闭 · 省电",new View.OnClickListener(){public void onClick(View v){if(!"off".equals(readLine(WIFI_STATE)))wifiToggle();}});
  net.addView(seg,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,px(44)+2*f));
  TextView hint=label("关闭后仍可阅读已下载的书，也更省电。",13,android.graphics.Typeface.DEFAULT,MID);hint.setPadding(0,px(8),0,0);net.addView(hint);
  // § 2, § 3 front light and warmth.
  panelLight(root);
  // § 4 state, with the way to 阅读优化.
  LinearLayout st=section(root,"4","状态");
  LinearLayout grid=new LinearLayout(this);grid.setOrientation(LinearLayout.HORIZONTAL);grid.addView(hair(true,1));
  memValue=statusCell(grid,"可用内存","—");
  Map<String,String> tuning=readTuning(TUNING);
  statusCell(grid,"空闲休眠",tuning!=null&&tuning.containsKey("idle-suspend-seconds")?(idleSeconds(tuning)/60)+" min":"—");
  String d=tuning==null?null:tuning.get("display");
  statusCell(grid,"显示方式","classic".equals(d)?"标准":"reagl".equals(d)?"REAGL":"reagl-text".equals(d)?"REAGL+":"—");
  st.addView(grid,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,px(40)));
  TextView more=label("阅读优化设置  ›",14,android.graphics.Typeface.DEFAULT,INK);more.setPadding(0,px(12),0,px(4));
  more.setClickable(true);more.setOnClickListener(new View.OnClickListener(){public void onClick(View v){tuningLayout();}});st.addView(more);
  // Close bar, then the panel's lower edge; the space below closes too.
  root.addView(hair(false,1));
  TextView bar=label("——  上滑或点按收起  ——",12,MONO,MID);bar.setGravity(Gravity.CENTER);bar.setLetterSpacing(0.2f);bar.setMinHeight(px(44));bar.setPadding(0,px(14),0,px(14));
  bar.setClickable(true);bar.setOnClickListener(new View.OnClickListener(){public void onClick(View v){panelClose();}});root.addView(bar);
  screen.addView(hair(false,2));
  View rest=new View(this);rest.setClickable(true);rest.setOnClickListener(new View.OnClickListener(){public void onClick(View v){panelClose();}});
  screen.addView(rest,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,0,1));
  setContentView(screen);
  panelStatus();
 }
 private void panelStatus(){
  if(!panelShown)return;
  java.util.Calendar c=java.util.Calendar.getInstance();
  clock.setText(String.format(java.util.Locale.ROOT,"%02d:%02d",c.get(java.util.Calendar.HOUR_OF_DAY),c.get(java.util.Calendar.MINUTE)));
  String[] cn={"〇","一","二","三","四","五","六","七","八","九","十"};
  int m=c.get(java.util.Calendar.MONTH)+1,day=c.get(java.util.Calendar.DAY_OF_MONTH);
  String ms=m<=10?cn[m]:"十"+cn[m-10];
  String ds=day<=10?cn[day]:day<20?"十"+cn[day-10]:cn[day/10]+"十"+(day%10==0?"":cn[day%10]);
  String[] week={"日","一","二","三","四","五","六"};
  panelInfo.setText(ms+"月"+ds+"日 · 星期"+week[c.get(java.util.Calendar.DAY_OF_WEEK)-1]);
  memValue.setText(memAvailable());
  batteryRefresh();panelWifi();lightRefresh();
 }
 private float swipeX,swipeY;private boolean swipeTrack;
 @Override public boolean dispatchTouchEvent(android.view.MotionEvent e){
  if(panelShown){
   switch(e.getActionMasked()){
    case android.view.MotionEvent.ACTION_DOWN:swipeX=e.getX();swipeY=e.getY();swipeTrack=true;break;
    case android.view.MotionEvent.ACTION_POINTER_DOWN:swipeTrack=false;break;
    case android.view.MotionEvent.ACTION_UP:
     float up=swipeY-e.getY(),side=Math.abs(e.getX()-swipeX);
     if(swipeTrack&&up>=75*k&&up>=2*side){swipeTrack=false;
      e.setAction(android.view.MotionEvent.ACTION_CANCEL);super.dispatchTouchEvent(e);
      System.out.println("APK_RESIDENT_PANEL_SWIPE_UP");panelClose();return true;}
     break;
   }
  }
  return super.dispatchTouchEvent(e);
 }
 private void panelClose(){
  if(!panelOnly()&&panelFromHome){panelFromHome=false;residentLayout();residentStatus();return;}
  if(panelOnly()){panelShown=false;finish();overridePendingTransition(0,0);System.out.println("APK_PANEL_CLOSED");return;}
  if(VERIFIED.isFile()&&!STARTING.isFile()){if(request("resume-weread","正在回到书页…"))return;}
  residentLayout();residentStatus();
 }
 // KOReader's 阅读优化 menu item: the host writes a new open-tuning marker;
 // each one opens the page once (the last one seen is kept in files/).
 private static final File OPEN_TUNING=new File("/data/local/tmp/kobo-resident/open-tuning");
 private boolean openTuningRequested(){
  String mark=readLine(OPEN_TUNING);if(mark==null)return false;
  File seen=new File(getFilesDir(),"open-tuning.seen");
  if(mark.equals(readLine(seen)))return false;
  try(FileOutputStream out=new FileOutputStream(seen)){out.write((mark+"\n").getBytes("UTF-8"));}catch(Exception error){return false;}
  System.out.println("APK_RESIDENT_OPEN_TUNING");return true;
 }
 private static String readLine(File f){
  try(java.io.BufferedReader r=new java.io.BufferedReader(new java.io.InputStreamReader(new java.io.FileInputStream(f),"UTF-8"))){return r.readLine();}catch(Exception error){return null;}
 }
 private static Map<String,String> readTuning(File f){
  Map<String,String> m=new HashMap<String,String>();
  try(java.io.BufferedReader r=new java.io.BufferedReader(new java.io.InputStreamReader(new java.io.FileInputStream(f),"UTF-8"))){
   for(String line;(line=r.readLine())!=null;){int sp=line.indexOf(' ');if(sp>0)m.put(line.substring(0,sp),line.substring(sp+1).trim());}
  }catch(Exception error){return null;}
  return m;
 }
 private static void box(TextView b,boolean on){
  GradientDrawable frame=new GradientDrawable();frame.setColor(on?Color.BLACK:Color.WHITE);frame.setStroke(3,Color.BLACK);frame.setCornerRadius(10);
  b.setBackground(frame);b.setTextColor(on?Color.WHITE:Color.BLACK);
 }
 private TextView text(LinearLayout parent,String value,float size,int top){
  TextView t=new TextView(this);t.setText(value);t.setTextSize(size);t.setTextColor(Color.BLACK);t.setPadding(0,top,0,0);parent.addView(t);return t;
 }
 private void line(LinearLayout parent){
  View v=new View(this);v.setBackgroundColor(Color.GRAY);parent.addView(v,new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,2));
 }
 private TextView row(LinearLayout parent,String title,String note,View.OnClickListener click,TextView[] notes,int index){
  LinearLayout r=new LinearLayout(this);r.setOrientation(LinearLayout.HORIZONTAL);r.setGravity(Gravity.CENTER_VERTICAL);r.setPadding(0,14,0,14);
  LinearLayout left=new LinearLayout(this);left.setOrientation(LinearLayout.VERTICAL);
  text(left,title,19,0);
  if(note!=null){TextView n=text(left,note,14,4);n.setTextColor(0xFF333333);if(notes!=null)notes[index]=n;}
  r.addView(left,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));
  TextView b=new TextView(this);b.setTextSize(18);b.setGravity(Gravity.CENTER);b.setPadding(0,10,0,10);
  LinearLayout.LayoutParams bp=new LinearLayout.LayoutParams("翻页效果".equals(title)?220:130,LinearLayout.LayoutParams.WRAP_CONTENT);bp.leftMargin=24;r.addView(b,bp);
  r.setClickable(true);r.setOnClickListener(click);
  parent.addView(r);line(parent);return b;
 }
 private boolean advancedShown;
 private void tuningLayout(){tuningLayout(false);}
 private void leaveTuningPage(){
  if(advancedShown)tuningLayout();
  else if(panelOnly())panelLayout();
  else{residentLayout();residentStatus();}
 }
 private void tuningLayout(boolean advanced){
  panelShown=false;tocShown=false;ui=1f;
  Map<String,String> cur=readTuning(TUNING),start=readTuning(TUNING_START);
  if(start==null)start=cur;
  if(cur!=null&&!tuneLoaded){
   for(int i=0;i<TUNES.length;i++){want[i]=!"0".equals(cur.get(TUNES[i][0]));started[i]=!"0".equals(start.get(TUNES[i][0]));}
   if(cur.get("display")!=null)wantDisplay=cur.get("display");if(start.get("display")!=null)startDisplay=start.get("display");
   idleSupported=cur.containsKey("idle-suspend-seconds");
   wantIdle=idleSeconds(cur);startIdle=idleSeconds(start);
   sentWord=tuneWord();tuneLoaded=true;
  }
  if(cur!=null)compileInfo=compileText(cur.get("compile"));
  tuningShown=true;advancedShown=advanced;buttons.clear();armed=null;
  java.util.Arrays.fill(tuneBoxes,null);java.util.Arrays.fill(tuneNotes,null);
  java.util.Arrays.fill(displayBoxes,null);
  restartButton=null;compileButton=null;
  ScrollView sv=new ScrollView(this);sv.setBackgroundColor(Color.WHITE);
  LinearLayout root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setPadding(48,48,48,48);sv.addView(root);
  LinearLayout head=new LinearLayout(this);head.setOrientation(LinearLayout.HORIZONTAL);head.setGravity(Gravity.CENTER_VERTICAL);
  TextView title=new TextView(this);title.setText(advanced?"高级设置":"阅读优化");title.setTextSize(28);title.setTextColor(Color.BLACK);
  head.addView(title,new LinearLayout.LayoutParams(0,LinearLayout.LayoutParams.WRAP_CONTENT,1));
  TextView back=new TextView(this);back.setText("返回");back.setTextSize(18);back.setGravity(Gravity.CENTER);back.setPadding(36,12,36,12);look(back,false);
  back.setClickable(true);back.setOnClickListener(new View.OnClickListener(){public void onClick(View v){leaveTuningPage();}});head.addView(back);
  root.addView(head);
  if(!advanced)text(root,accelerationText(cur),18,16);
  text(root,"",6,0);line(root);
  idleChoice=null;
  if(cur!=null){
   for(int i=0;i<TUNES.length;i++){final int k=i;
    String key=TUNES[i][0];
    boolean common="idle-suspend".equals(key)||"page-wipe".equals(key);
    if(!cur.containsKey(key)||common==advanced)continue;
    tuneBoxes[i]=row(root,TUNES[i][1],TUNES[i][2],new View.OnClickListener(){public void onClick(View v){want[k]=!want[k];refreshTuning();sendTune();}},tuneNotes,i);
    if(idleSupported&&"idle-suspend".equals(TUNES[i][0])){
     idleChoice=button(root,"",new View.OnClickListener(){public void onClick(View v){
      String[] labels=new String[IDLE_MINUTES.length];int selected=0;
      for(int j=0;j<labels.length;j++){
       labels[j]=IDLE_MINUTES[j]+" 分钟";
       if(wantIdle==IDLE_MINUTES[j]*60)selected=j;
      }
      new android.app.AlertDialog.Builder(HomeActivity.this).setTitle("自动休眠等待时间")
       .setSingleChoiceItems(labels,selected,new android.content.DialogInterface.OnClickListener(){
        public void onClick(android.content.DialogInterface dialog,int which){
        wantIdle=IDLE_MINUTES[which]*60;dialog.dismiss();refreshTuning();sendTune();
        }
       }).show();
     }});
    }
   }
   if(!advanced){
   text(root,"显示效果",19,28);text(root,"",6,0);line(root);
   for(int i=0;i<DISPLAYS.length;i++){final int k=i;
    displayBoxes[i]=row(root,DISPLAYS[i][1],null,new View.OnClickListener(){public void onClick(View v){wantDisplay=DISPLAYS[k][0];refreshTuning();sendTune();}},null,i);
   }
  }
  }
  tuneStatus=text(root,cur==null?"暂时读不到当前设置，请重启 Android 后再试。":"设置保存后，重启微信读书生效。",17,16);
  if(!advanced){
  restartButton=button(root,"重启微信读书（设置随之生效）",new View.OnClickListener(){public void onClick(View v){confirm(restartButton,"再点一次：重启微信读书（约 1 分钟）","restart");}});
  compileButton=button(root,"重新编译加速文件并重启",new View.OnClickListener(){public void onClick(View v){confirm(compileButton,"再点一次：编译并重启（约 3 分钟）","compile");}});
  text(root,"编译用的是阅读时记录的常用代码，读过一段时间后再编译效果更好。"+compileInfo,14,16).setTextColor(0xFF333333);
  if(cur!=null)button(root,"高级设置",new View.OnClickListener(){public void onClick(View v){tuningLayout(true);}});
  }
  setContentView(sv);refreshTuning();sendTune();
  System.out.println("APK_RESIDENT_TUNING_SHOWN loaded="+(cur!=null));
 }
 private static String compileText(String c){
  if(c==null||c.startsWith("none"))return "";
  String[] p=c.split(" ");
  if(p.length>=4&&"0".equals(p[0]))return "\n上次编译："+p[3].replace('_',' ')+"，成功，"+p[1]+" MB，用时 "+p[2]+" 秒。";
  return "\n上次编译"+(p.length>=4?"（"+p[3].replace('_',' ')+"）":"")+"没有完成。";
 }
 private static int idleSeconds(Map<String,String> tuning){
  String value=tuning.get("idle-suspend-seconds");
  for(int minutes:IDLE_MINUTES)if(Integer.toString(minutes*60).equals(value))return minutes*60;
  return 300;
 }
 private void refreshTuning(){
  if(idleChoice!=null)idleChoice.setText("自动休眠等待时间  "+(wantIdle/60)+" 分钟"+(wantIdle!=startIdle?"（重启后生效）":""));
  for(int i=0;i<TUNES.length;i++){
   if(tuneBoxes[i]==null)continue;
   tuneBoxes[i].setText("page-wipe".equals(TUNES[i][0])?(want[i]?"分区渐显":"普通翻页"):(want[i]?"开":"关"));box(tuneBoxes[i],want[i]);
   tuneNotes[i].setText(TUNES[i][2]+(want[i]!=started[i]?"（已改，重启后生效）":""));
  }
  for(int i=0;i<DISPLAYS.length;i++){
   if(displayBoxes[i]==null)continue;
   boolean on=DISPLAYS[i][0].equals(wantDisplay);
   displayBoxes[i].setText(on?"✓":(DISPLAYS[i][0].equals(startDisplay)?"当前":""));box(displayBoxes[i],on);
  }
 }
 private String tuneWord(){
  StringBuilder b=new StringBuilder("set-");
  for(boolean w:want)b.append(w?'y':'n');
  String d="t";for(String[] x:DISPLAYS)if(x[0].equals(wantDisplay))d=x[2];
  b.append('-').append(d);
  if(idleSupported)b.append('-').append(wantIdle);
  return b.toString();
 }
 // Two taps (within 5 s) for the actions that end the session.
 private void confirm(TextView b,String prompt,String action){
  long now=android.os.SystemClock.uptimeMillis();
  if(armed!=b||now-armedAt>5000){
   if(armed!=null)armed.setText(armed==restartButton?"重启微信读书（设置随之生效）":"重新编译加速文件并重启");
   armed=b;armedAt=now;b.setText(prompt);return;
  }
  armed=null;actionWord=action;b.setText(action.equals("compile")?"正在编译并重启…":"正在重启…");
  tuneStatus.setText(action.equals("compile")?"正在关闭 Android，编译约一两分钟，完成后自动打开微信读书。":"正在重启微信读书，约 1 分钟后自动打开。");
  sendTune();
 }
 private void sendTune(){handler.removeCallbacks(tuneSender);handler.post(tuneSender);}
 private final Runnable tuneSender=new Runnable(){public void run(){
  File dir=getFilesDir(),pending=new File(dir,"resident-request.pending"),done=new File(dir,"resident-request");
  if(done.exists()){handler.postDelayed(this,300);return;}
  String w=tuneWord(),send=null;
  if(!w.equals(sentWord))send=w;else if(actionWord!=null){send=actionWord;actionWord=null;}
  if(send==null){handler.postDelayed(tuneCheck,1000);return;}
  try{
   try(FileOutputStream out=new FileOutputStream(pending)){out.write((send+"\n").getBytes("UTF-8"));}
   if(!pending.renameTo(done))throw new java.io.IOException("rename failed");
   if(send.startsWith("set-"))sentWord=send;
   System.out.println("APK_RESIDENT_REQUEST kind="+send);
  }catch(Exception error){pending.delete();if(tuneStatus!=null)tuneStatus.setText("无法保存设置："+error.getMessage());return;}
  handler.postDelayed(this,300);
 }};
 // After the host took the last request: does its state file match?
 private final Runnable tuneCheck=new Runnable(){public void run(){
  if(!tuningShown||tuneStatus==null||actionWord!=null)return;
  Map<String,String> cur=readTuning(TUNING);boolean ok=cur!=null&&wantDisplay.equals(cur.get("display"));
  for(int i=0;ok&&i<TUNES.length;i++)ok=!cur.containsKey(TUNES[i][0])||want[i]==!"0".equals(cur.get(TUNES[i][0]));
  if(ok&&idleSupported)ok=wantIdle==idleSeconds(cur);
  boolean changed=!wantDisplay.equals(startDisplay)||(idleSupported&&wantIdle!=startIdle);for(int i=0;i<TUNES.length;i++)changed|=cur!=null&&cur.containsKey(TUNES[i][0])&&want[i]!=started[i];
  if(restartButton!=null&&restartButton.getText().toString().startsWith("正在"))return;
  tuneStatus.setText(!ok?"设置还没保存好，请稍候再看。":changed?"已保存。点下面“重启微信读书”后生效。":"已保存，与当前运行的设置相同。");
 }};
 @Override public void onBackPressed(){if(promptShown){promptClose();return;}if(panelShown){panelClose();return;}if(tuningShown){leaveTuningPage();return;}super.onBackPressed();}
 // The panel is laid out here, before the window is shown again: from
 // onResume the old page was on the e-ink screen for a moment first.
 private boolean panelFresh;
 @Override protected void onNewIntent(Intent intent){super.onNewIntent(intent);
  if(panelOnly()){if(netPromptRequested()){promptLayout();return;}if(!panelShown&&!promptShown)panelLayout();return;}
  if(resident&&openPanelRequested()){panelLayout();panelFresh=true;return;}
  if(tuningShown){residentLayout();residentStatus();}}
 private final Runnable openTimeout=new Runnable(){public void run(){
  if(!openPending)return;
  openPending=false;
  if(homeResumed&&!tuningShown&&!panelShown){
   look(openButton,false);residentStatus();
   if(!STARTING.isFile())status.setText("暂未返回微信读书，请重试。");
  }
 }};
 private void openWeRead(){
  if(openPending||STARTING.isFile())return;
  boolean resume=VERIFIED.isFile();
  if(!request(resume?"resume-weread":"open-weread",resume?"正在返回微信读书…":"正在打开微信读书…"))return;
  openPending=true;
  openButton.setEnabled(false);
  openButton.setText(resume?"正在返回…":"正在打开微信读书…");
  handler.postDelayed(openTimeout,resume?15000:30000);
 }
 private boolean request(String kind,String message){
  File dir=getFilesDir(),pending=new File(dir,"resident-request.pending"),done=new File(dir,"resident-request");
  try{
   if(done.exists()){status.setText("上一个操作仍在处理，请稍候。");return false;}
   try(FileOutputStream out=new FileOutputStream(pending)){out.write((kind+"\n").getBytes("UTF-8"));}
   if(!pending.renameTo(done))throw new java.io.IOException("rename failed");
   status.setText(message);System.out.println("APK_RESIDENT_REQUEST kind="+kind);return true;
  }catch(Exception error){pending.delete();status.setText("无法发送请求："+error.getMessage());return false;}
 }
 @Override protected void onResume(){super.onResume();homeResumed=true;
  for(TextView b:buttons)if(b!=openButton||!openPending)look(b,false);
  if(panelOnly()){if(panelShown)panelStatus();System.out.println(promptShown?"APK_NET_PROMPT_READY":"APK_PANEL_READY");return;}
  if(resident){
   if(panelFresh){panelFresh=false;panelStatus();System.out.println("APK_RESIDENT_PANEL_READY");return;}
   if(openPanelRequested()){panelLayout();System.out.println("APK_RESIDENT_PANEL_READY");return;}
   if(openTuningRequested())tuningLayout();
   else if(panelShown){residentLayout();residentStatus();}
   else if(!tuningShown)residentStatus();
   System.out.println("APK_RESIDENT_HOME_READY");return;
  }
  try {
   String profile=(String)Class.forName("android.os.SystemProperties").getMethod("get",String.class).invoke(null,"kobo.lab.startup.profile");
   if("reading".equals(profile)){status.setText("正在启动微信读书…");System.out.println("APK_READING_HOME_READY");return;}
  }catch(Exception error){throw new RuntimeException(error);}

  if(launched && leftHome){status.setText("测试 Activity 已退出并返回主页。\n应用 UID："+android.os.Process.myUid()+"\n\n微信读书尚未启动。");System.out.println("APK_ACTIVITY_RETURNED_TO_HOME");}
  if(!scheduled){scheduled=true;new Handler().postDelayed(new Runnable(){public void run(){launched=true;startActivity(new Intent(HomeActivity.this,ProbeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));}},1500);}
 }
 // The prewarm launch takes input focus from this launcher at once, while its
 // picture stays on screen until WeRead draws (~20 s): say so on it.
 @Override protected void onPause(){homeResumed=false;openPending=false;handler.removeCallbacks(openTimeout);if(resident&&STARTING.isFile()){status.setText(STARTING_PAUSED_TEXT);System.out.println("APK_RESIDENT_PAUSED_STARTING");}if(launched)leftHome=true;super.onPause();}
}
