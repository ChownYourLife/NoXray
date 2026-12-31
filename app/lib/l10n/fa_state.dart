// Persian strings for tr(); see l10n.dart.
const faState = <String, String>{
  // Enum titles (lib/core/models.dart)
  'Rules': 'قوانین',
  'Global': 'سراسری',
  'System Proxy': 'پروکسی سیستم',
  'TUN': 'TUN',
  'Loyalsoldier (global, enhanced)': 'Loyalsoldier (سراسری، تقویت‌شده)',
  'Chocolate4U (optimized for Iran)': 'Chocolate4U (بهینه‌شده برای ایران)',
  'v2fly (official)': 'v2fly (رسمی)',

  // Tray / menu bar
  'Added by you': 'افزوده‌های شما',
  'Open NoXray': 'باز کردن NoXray',
  'Quit NoXray': 'خروج از NoXray',

  // App state
  'No server selected': 'سروری انتخاب نشده',
  'Deleted chain': 'زنجیرهٔ حذف‌شده',
  'VPN connections are unavailable in this iOS preview.': 'در این نسخهٔ پیش‌نمایش iOS، اتصال به VPN امکان‌پذیر نیست.',
  'Tailscale sign-in is unavailable in this iOS preview.': 'در این نسخهٔ پیش‌نمایش iOS، ورود به Tailscale امکان‌پذیر نیست.',
  'Every app on this device goes through the VPN.': 'همهٔ برنامه‌های این دستگاه از VPN عبور می‌کنند.',
  'Apps that follow the system proxy go through NoXray. Use TUN for apps that ignore it.':
      'برنامه‌هایی که از پروکسی سیستم پیروی می‌کنند از NoXray عبور می‌کنند. برای برنامه‌هایی که آن را نادیده می‌گیرند از TUN استفاده کنید.',
  'All IPv4 traffic goes through {0}.': 'همهٔ ترافیک IPv4 از {0} عبور می‌کند.',
  'the TUN interface': 'رابط TUN',
  'Captures every app, including ones that ignore the proxy settings.':
      'ترافیک همهٔ برنامه‌ها را می‌گیرد، حتی آن‌هایی که تنظیمات پروکسی را نادیده می‌گیرند.',
  'Only apps you point at 127.0.0.1:{0} (SOCKS) or :{1} (HTTP).':
      'فقط برنامه‌هایی که خودتان روی 127.0.0.1:{0} (SOCKS) یا 127.0.0.1:{1} (HTTP) تنظیم کنید.',
  "This copy of NoXray was built without NoDelay's Xray core, so it can't connect. Build the app with {0}, or run {1} once while developing.":
      'این نسخه از NoXray بدون هستهٔ Xray ساخت NoDelay ساخته شده و نمی‌تواند وصل شود. برنامه را با {0} بسازید، یا هنگام توسعه یک بار {1} را اجرا کنید.',
  'Choose a server first.': 'ابتدا یک سرور انتخاب کنید.',
  'Select a server first.': 'ابتدا یک سرور انتخاب کنید.',
  'Xray rejected the configuration:\n{0}': 'Xray کانفیگ را نپذیرفت:\n{0}',
  'Port {0} is already in use by another app. Change it in Settings › Local proxy.':
      'برنامهٔ دیگری از پورت {0} استفاده می‌کند. آن را در تنظیمات › پروکسی محلی عوض کنید.',
  "Xray didn't start. Open Logs for details.": 'Xray اجرا نشد. برای جزئیات، گزارش‌ها را باز کنید.',
  'NoXray needs permission to set up a VPN.': 'NoXray برای راه‌اندازی VPN به اجازه نیاز دارد.',
  'The VPN stopped.': 'VPN متوقف شد.',
  'Xray stopped. The kill switch is blocking traffic until you reconnect or turn it off.':
      'Xray متوقف شد. کیل‌سوییچ تا وقتی دوباره وصل شوید یا آن را خاموش کنید، ترافیک را مسدود می‌کند.',
  'Xray stopped unexpectedly.': 'Xray ناگهان متوقف شد.',
  'Reconnect failed. The kill switch is blocking traffic.':
      'اتصال دوباره ناموفق بود. کیل‌سوییچ ترافیک را مسدود کرده است.',
  'TUN mode needs an active network connection (Wi-Fi or Ethernet).':
      'حالت TUN به یک اتصال شبکهٔ فعال (Wi-Fi یا اترنت) نیاز دارد.',
  'No free local port for TUN mode.': 'هیچ پورت محلی آزادی برای حالت TUN پیدا نشد.',
  "TUN mode isn't ready. Check your network connection and try again.":
      'حالت TUN آماده نیست. اتصال شبکه را بررسی کنید و دوباره تلاش کنید.',
  "TUN mode couldn't start: {0}": 'حالت TUN اجرا نشد: {0}',
  'TUN mode stopped. The kill switch is blocking traffic until you reconnect or turn it off.':
      'حالت TUN متوقف شد. کیل‌سوییچ تا وقتی دوباره وصل شوید یا آن را خاموش کنید، ترافیک را مسدود می‌کند.',
  'TUN mode stopped unexpectedly.': 'حالت TUN ناگهان متوقف شد.',
  '{0} copy': '{0} (کپی)',
  'The clipboard is empty.': 'کلیپ‌بورد خالی است.',
  'Added subscription {0}.': 'اشتراک {0} اضافه شد.',
  'Updating subscription {0}.': 'در حال به‌روزرسانی اشتراک {0}…',
  'That NoXray link has nothing to add.': 'این لینک NoXray چیزی برای افزودن ندارد.',
  "Couldn't find a proxy outbound in that JSON.": 'هیچ خروجی پروکسی در این JSON پیدا نشد.',
  'Imported 1 custom config.': 'یک کانفیگ سفارشی وارد شد.',
  'Imported {0} custom configs.': '{0} کانفیگ سفارشی وارد شد.',
  'No share links found.': 'هیچ لینک اشتراک‌گذاری پیدا نشد.',
  "Couldn't import: {0}": 'وارد کردن ممکن نشد: {0}',
  'Imported 1 server.': 'یک سرور وارد شد.',
  'Imported {0} servers.': '{0} سرور وارد شد.',
  'Skipped {0} (see Logs).': '{0} مورد رد شد (گزارش‌ها را ببینید).',
  'Invalid URL': 'نشانی نامعتبر',
  'The subscription returned no servers.': 'اشتراک هیچ سروری برنگرداند.',
  "Delay tests on this platform need the VPN service, which isn't here yet.":
      'تست تأخیر در این پلتفرم به سرویس VPN نیاز دارد که هنوز اضافه نشده است.',
  'None of these servers responded.': 'هیچ‌کدام از این سرورها پاسخ ندادند.',
  'Fastest: {0} ({1} ms).': 'سریع‌ترین: {0} ({1} میلی‌ثانیه).',
  '“{0}” is no longer in {1}. Switched to {2}.': '«{0}» دیگر در {1} نیست. به {2} تغییر کرد.',
  'On phones, use the system setting “Always-on VPN” with “Block connections without VPN”.':
      'در گوشی‌ها از تنظیم سیستمی «VPN همیشه روشن» همراه با «مسدود کردن اتصال‌های بدون VPN» استفاده کنید.',
  'TUN mode stopped, so the kill switch no longer blocks traffic. Reconnect to be protected again.':
      'حالت TUN متوقف شد، بنابراین کیل‌سوییچ دیگر ترافیک را مسدود نمی‌کند. برای محافظت دوباره، وصل شوید.',
  'On Windows the kill switch works in TUN mode. Switch to TUN mode first.':
      'در ویندوز کیل‌سوییچ در حالت TUN کار می‌کند. اول به حالت TUN بروید.',
  "The kill switch isn't available on this platform yet.":
      'کیل‌سوییچ هنوز در این پلتفرم در دسترس نیست.',
  "TUN mode isn't available on this platform yet.": 'حالت TUN هنوز در این پلتفرم در دسترس نیست.',
  "The helper was installed but sudo doesn't accept it ({0}).":
      'ابزار کمکی نصب شد، اما sudo آن را نمی‌پذیرد ({0}).',
  'The protected Xray copy for TUN mode is missing. Reinstall the helper.':
      'نسخهٔ محافظت‌شدهٔ Xray برای حالت TUN پیدا نشد. ابزار کمکی را دوباره نصب کنید.',
  'TUN core updated ({0}).': 'هستهٔ TUN به‌روزرسانی شد ({0}).',
  'unknown version': 'نسخهٔ نامشخص',
  'Helper installed.': 'ابزار کمکی نصب شد.',
  'Helper removed.': 'ابزار کمکی حذف شد.',
  "Couldn't change the login item: {0}": 'تغییر اجرای خودکار هنگام ورود ممکن نشد: {0}',
  'Updating geo files…': 'در حال به‌روزرسانی فایل‌های Geo…',
  'Geo files updated.': 'فایل‌های Geo به‌روزرسانی شدند.',
  'Also through Xray: {0}.': 'این برنامه‌ها هم از Xray عبور می‌کنند: {0}.',
  "Windows didn't give NoXray administrator rights for TUN.":
      'ویندوز به NoXray اجازهٔ مدیر سیستم برای TUN را نداد.',
  "Xray couldn't create the TUN adapter.": 'Xray نتوانست آداپتور TUN را بسازد.',
  'wintun.dll is missing next to the Xray core. Reinstall NoXray.':
      'فایل wintun.dll کنار هستهٔ Xray نیست. NoXray را دوباره نصب کنید.',
  "The NoXray helper isn't authorized. Reinstall it in Settings › Kill switch.":
      'ابزار کمکی NoXray مجوز ندارد. آن را در تنظیمات › کیل‌سوییچ دوباره نصب کنید.',
  'The NoXray helper failed (code {0}).': 'ابزار کمکی NoXray با خطا روبه‌رو شد (کد {0}).',
  'The {0} transport was removed from Xray-core (use XHTTP instead).':
      'انتقال {0} از هستهٔ Xray حذف شده است (به‌جای آن از XHTTP استفاده کنید).',
  'Unknown transport “{0}”.': 'انتقال ناشناخته: «{0}».',

  // Latency errors (engine.dart)
  'Timeout': 'اتمام مهلت',
  'No free local ports': 'پورت محلی آزاد نیست',
  'Test core failed to start': 'هستهٔ تست اجرا نشد',
  "Couldn't start Xray": 'اجرای Xray ممکن نشد',

  // Helper status (mac_helper.dart)
  'Checking…': 'در حال بررسی…',
  'Not installed': 'نصب نشده',
  'Installed (v{0})': 'نصب‌شده (نسخهٔ {0})',
  'Update needed (installed v{0})': 'نیاز به به‌روزرسانی (نسخهٔ نصب‌شده {0})',
  'Installed, but not authorized': 'نصب‌شده، اما مجوز ندارد',

  // Relative times (format.dart); 'expired' is in fa_servers.dart
  'just now': 'همین حالا',
  '{0} min ago': '{0} دقیقه پیش',
  '{0} h ago': '{0} ساعت پیش',
  'yesterday': 'دیروز',
  '{0} days ago': '{0} روز پیش',
  'in {0} day': '{0} روز دیگر',
  'in {0} days': '{0} روز دیگر',
  'in {0} h': '{0} ساعت دیگر',
  'in {0} min': '{0} دقیقه دیگر',

  // Leak test
  'Leak test': 'تست نشت',
  'Not enough data to score': 'داده برای امتیازدهی کافی نیست',
  '{0} of {1} sources checked': '{0} از {1} منبع بررسی شد',
  'Flagged as a VPN': 'به‌عنوان VPN شناخته شده',
  'Flagged as a proxy': 'به‌عنوان پروکسی شناخته شده',
  'High fraud risk': 'ریسک تقلب بالا',
  'Some fraud risk': 'کمی ریسک تقلب',
  'Tor exit': 'خروجی Tor',
  'On an attack and botnet blocklist (DroneBL)': 'در فهرست سیاه حمله و بات‌نت (DroneBL)',
  'On an email blocklist: {0}': 'در فهرست سیاه ایمیل: {0}',
  'Registered in {0} but located in {1}': 'ثبت‌شده در {0} ولی واقع در {1}',
  'Registered in the country it is located in': 'در همان کشوری ثبت شده که در آن قرار دارد',
  'Route is signed (RPKI valid)': 'مسیر امضا شده است (RPKI معتبر)',
  'Route signature is invalid (RPKI)': 'امضای مسیر نامعتبر است (RPKI)',
  'Full report on cleanip.io': 'گزارش کامل در cleanip.io',
  'Run test': 'اجرای تست',
  'Run again': 'اجرای دوباره',
  'Shows the IP and DNS servers websites see, and how clean that IP looks to them.':
      'نشان می‌دهد سایت‌ها کدام IP و سرورهای DNS را می‌بینند و آن IP از نگاهشان چقدر تمیز است.',
  'IP': 'IP',
  'IP score': 'امتیاز IP',
  'DNS': 'DNS',
  'Unavailable': 'در دسترس نیست',
  'Residential': 'خانگی',
  'Business': 'تجاری',
  'Hosting': 'دیتاسنتر',
  'Mobile': 'اینترنت همراه',
  "This is an Iranian IP: your traffic isn't going through the proxy.":
      'این یک IP ایرانی است: ترافیک شما از پروکسی عبور نمی‌کند.',
  'Leaking: an Iranian DNS server answered': 'نشت: یک سرور DNS ایرانی پاسخ داد',
  "No leak: your DNS server isn't in Iran": 'بدون نشت: سرور DNS شما در ایران نیست',
  'No leak: none of the {0} DNS servers are in Iran': 'بدون نشت: هیچ‌کدام از {0} سرور DNS در ایران نیست',
  'No DNS servers answered': 'هیچ سرور DNS پاسخ نداد',
  'Tested through NoXray': 'از طریق NoXray آزمایش شد',
  'Tested without NoXray: not connected': 'بدون NoXray آزمایش شد: متصل نیستید',
  'The leak test could not finish: {0}': 'تست نشت کامل نشد: {0}',
  'Only the apps you picked go through the VPN.': 'فقط برنامه‌هایی که انتخاب کرده‌اید از VPN عبور می‌کنند.',
  'Every app goes through the VPN, except the ones you picked.': 'همهٔ برنامه‌ها به‌جز آن‌هایی که انتخاب کرده‌اید از VPN عبور می‌کنند.',
  'NoXray {0} is available. Get it in Settings › About.': 'NoXray {0} آماده است. از تنظیمات › درباره دریافتش کنید.',
  'NoXray is up to date.': 'NoXray به‌روز است.',
  "Couldn't check for updates: {0}": 'بررسی به‌روزرسانی انجام نشد: {0}',
  'Downloading NoXray {0}…': 'در حال دانلود NoXray {0}…',
  'Connected, but nothing loads through {0}: {1}': 'وصل شد، اما از طریق {0} چیزی باز نمی‌شود: {1}',
  'Removed server': 'سرور حذف‌شده',
  'History': 'تاریخچه',
  '{0} in 30 days': '{0} در ۳۰ روز',
  'Last 14 days, through the proxy': '۱۴ روز گذشته، از طریق پروکسی',
  'Clear history': 'پاک کردن تاریخچه',
  'Starting core…': 'در حال اجرای هسته…',
  'Setting up proxy…': 'در حال تنظیم پروکسی…',
  'Checking traffic…': 'در حال بررسی ترافیک…',
  'Auto (fastest)': 'خودکار (سریع‌ترین)',
  'Using {0}': 'در حال استفاده از {0}',
  'Automatic failover · {0} servers': 'تغییر خودکار · {0} سرور',
  'Automatic failover · {0} of {1} servers (limit {2})': 'تغییر خودکار · {0} از {1} سرور (سقف {2})',
  'Initial selection': 'انتخاب اولیه',
  'Failover / faster server': 'تغییر خودکار / سرور سریع‌تر',
  'Incomplete chain · 1 missing server — choose a replacement':
      'زنجیرهٔ ناقص · ۱ سرور حذف شده — جایگزین انتخاب کنید',
  'Incomplete chain · {0} missing servers — choose a replacement':
      'زنجیرهٔ ناقص · {0} سرور حذف شده — جایگزین انتخاب کنید',
  'Chain “{0}” is missing a server. Edit it to choose a replacement.':
      'زنجیرهٔ «{0}» یک سرور کم دارد. برای انتخاب جایگزین آن را ویرایش کنید.',
  'Proxy exit': 'خروجی پروکسی',
  'OS DNS': 'DNS سیستم‌عامل',
  'IPv6': 'IPv6',
  'WebRTC': 'WebRTC',
  'Could not determine exit IP': 'تشخیص IP خروجی ممکن نشد',
  'Leaking: proxy DNS resolved outside the exit network':
      'نشت: DNS پروکسی بیرون از شبکهٔ خروجی پاسخ داد',
  'Exit IP {0}, but no proxy DNS servers answered':
      'IP خروجی {0} است، اما هیچ سرور DNS پروکسی پاسخ نداد',
  'Proxy exit {0} ({1}); DNS stayed on the proxy path':
      'خروجی پروکسی {0} ({1})؛ DNS در مسیر پروکسی ماند',
  'Direct exit {0} ({1}); NoXray is disconnected':
      'خروجی مستقیم {0} ({1})؛ NoXray متصل نیست',
  'No OS DNS servers answered': 'هیچ سرور DNS سیستم‌عامل پاسخ نداد',
  'OS resolver answered directly (not connected)': 'DNS سیستم‌عامل مستقیم پاسخ داد (متصل نیستید)',
  'Leaking: OS DNS bypassed the tunnel': 'نشت: DNS سیستم‌عامل از تونل عبور نکرد',
  'OS DNS uses the system resolver in proxy mode (use TUN to capture OS DNS)':
      'در حالت پروکسی، سیستم‌عامل از DNS خودش استفاده می‌کند (برای گرفتن DNS سیستم از TUN استفاده کنید)',
  'OS DNS stayed inside NoXray': 'DNS سیستم‌عامل داخل NoXray ماند',
  'Exit IPv6: {0}': 'IPv6 خروجی: {0}',
  'Direct IPv6: {0}': 'IPv6 مستقیم: {0}',
  'Direct IPv6 is reachable outside the proxy ({0})':
      'IPv6 مستقیم بیرون از پروکسی در دسترس است ({0})',
  'IPv6 routed via exit: {0}': 'IPv6 از مسیر خروجی عبور کرد: {0}',
  'No public IPv6 address detected': 'نشانی IPv6 عمومی دیده نشد',
  'Browser-only check: TUN captures UDP, verify WebRTC in your browser':
      'بررسی فقط در مرورگر: TUN ترافیک UDP را می‌گیرد؛ WebRTC را در مرورگر بررسی کنید',
  'Browser-only check: HTTP/SOCKS proxy does not block browser WebRTC UDP':
      'بررسی فقط در مرورگر: پروکسی HTTP/SOCKS ترافیک UDP مرورگر (WebRTC) را مسدود نمی‌کند',
  'Browser-only check: not testable outside a web browser':
      'بررسی فقط در مرورگر: بیرون از مرورگر قابل آزمایش نیست',
  'WebRTC STUN/ICE leaks depend on browser settings and cannot be measured by a native client.':
      'نشت STUN/ICE در WebRTC به تنظیمات مرورگر بستگی دارد و با برنامهٔ بومی اندازه‌گیری نمی‌شود.',
  'Switched to Plain look for smoother frames.': 'برای روانی بیشتر، ظاهر ساده فعال شد.',
  'Renew': 'تمدید',
  'Dismiss': 'بستن',
  'Add & connect': 'افزودن و اتصال',
  'Clipboard has subscription {0}. Add and connect?': 'اشتراک {0} در کلیپ‌بورد است. اضافه و وصل شود؟',
  'Clipboard has {0}. Add and connect?': '{0} در کلیپ‌بورد است. اضافه و وصل شود؟',
  '{0} has expired and used all its data.': 'اشتراک {0} منقضی شده و حجم آن تمام شده است.',
  '{0} has expired.': 'اشتراک {0} منقضی شده است.',
  '{0} has used all its data.': 'حجم اشتراک {0} تمام شده است.',
  '{0}: {1}% data used · {2}.': '{0}: {1}٪ مصرف شده · {2}.',
  '{0}: {1}% of data used.': '{0}: {1}٪ از حجم مصرف شده است.',
  '{0}: {1}.': '{0}: {1}.',
  "Tailscale servers don't have a delay test.": 'سرورهای Tailscale تست تأخیر ندارند.',
  'Signed in to Tailscale.': 'وارد Tailscale شدید.',
  'Sign in to Tailscale in your browser.': 'در مرورگر وارد Tailscale شوید.',
  "Tailscale didn't sign in: {0}": 'ورود به Tailscale انجام نشد: {0}',
  "Tailscale sign-in didn't finish. If your network needs an admin to approve devices, approve this one and try again.":
      'ورود به Tailscale تمام نشد. اگر شبکهٔ شما برای افزودن دستگاه تأیید مدیر می‌خواهد، این دستگاه را تأیید کنید و دوباره امتحان کنید.',
  'Tailscale needs you to sign in again. Disconnect, then connect.': 'باید دوباره وارد Tailscale شوید. اتصال را قطع و دوباره وصل کنید.',
};
