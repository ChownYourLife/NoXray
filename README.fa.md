<div align="center">

<img src="app/assets/icon/app_icon.png" width="120" alt="آیکون NoXray">

# NoXray 🦊

[English](README.md)

<p dir="rtl">با یه کلیک به سرور های NoDelay وصل میشید.<br>
NoXray یه کلاینت کوچیک Xray هست که خودمون ساختیم و هسته Xray تیون شده NoDelay هم داخلشه.</p>

[![آخرین نسخه](https://img.shields.io/github/v/release/ChownYourLife/NoXray?color=1E6BFF)](https://github.com/ChownYourLife/NoXray/releases/latest)
[![کانال تلگرام](https://img.shields.io/badge/Telegram-@NodelayVPN-26A5E4?logo=telegram&logoColor=white)](https://t.me/NodelayVPN)
![پلتفرم ها](https://img.shields.io/badge/macOS%20·%20Windows%20·%20Linux%20·%20Android-supported-3B5BDB)
![زبان ها](https://img.shields.io/badge/languages-English%20·%20Persian-F08C00)

<p dir="rtl">خبر ها و آپدیت ها و پشتیبانی توی کانال تلگراممونه: <a dir="ltr" href="https://t.me/NodelayVPN">@NodelayVPN</a></p>

</div>

<div dir="rtl">

## اسکرین شات ها

<p align="center">
  <img src="docs/screenshots/dashboard-fa.png" width="860" alt="داشبورد NoXray به فارسی">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/routing-en.png" alt="مسیریابی"></td>
    <td width="50%"><img src="docs/screenshots/dashboard-en.png" alt="داشبورد NoXray به انگلیسی"></td>
  </tr>
  <tr>
    <td align="center">مسیریابی: سایت های ایرانی مستقیم باز میشن و تبلیغات بسته میشه</td>
    <td align="center">همون داشبورد به انگلیسی</td>
  </tr>
</table>

## چیکار میکنه

- 🚀 هسته Xray که خود NoDelay تیون کرده
- 🛡️ کیل‌سوییچ
- 🌐 پروکسی سیستم و TUN روی دسکتاپ و VPN روی اندروید
- 🎯 انتخاب برنامه ها توی مک، ویندوز و اندروید: خودتون میگید کدوم برنامه از VPN رد بشه
- 🔍 تست نشت IP و DNS داخل خود برنامه با امتیاز تمیزی IP
- <img src="docs/flag-of-iran.png" height="18" alt="پرچم ایران"> مسیریابی هوشمند برای ایران
- 🚫 مسدود کردن تبلیغات
- 📊 حجم مصرفی و تاریخ انقضای ساب
- 🔗 زنجیره پروکسی با چند تا سرور
- 🧩 همه پروتکل های اصلی
- 🖧 Tailscale داخل خود برنامه: دستگاه هاتون با هر سروری در دسترسن و میتونید از exit node هم وصل بشید

## پلتفرم ها

| | پلتفرم | وضعیت |
|---|---|---|
| 🍎 | مک (macOS 12 به بالا) | ✅ پروکسی سیستم، حالت TUN، انتخاب برنامه ها، کیل‌سوییچ، آیکون منو بار و اجرا هنگام ورود به سیستم |
| 🪟 | ویندوز | ✅ پروکسی سیستم، حالت TUN و انتخاب برنامه ها (با Wintun)، کیل‌سوییچ توی حالت TUN، آیکون کنار ساعت و اجرا هنگام ورود به سیستم |
| 🐧 | لینوکس (GNOME و KDE) | ✅ پروکسی سیستم، حالت TUN، آیکون کنار ساعت و اجرا هنگام ورود به سیستم<br>🔜 کیل‌سوییچ |
| 🤖 | اندروید 7 به بالا | ✅ وی‌پی‌ان برای همه برنامه ها یا فقط اونایی که انتخاب میکنید، کیل‌سوییچ، دکمه Quick Settings و ویجت صفحه اصلی |
| 📱 | iOS | 🔜 به زودی |

## نصب و اتصال

1. آخرین نسخه مک، ویندوز، لینوکس یا اندروید رو از [Releases](https://github.com/ChownYourLife/NoXray/releases/latest) دانلود کنید.
2. لینک یا ساب NoDelay رو کپی کنید.
3. برنامه رو باز کنید و «وارد کردن» رو بزنید. میانبرش روی مک <kbd dir="ltr">⇧⌘V</kbd> و روی ویندوز و لینوکس <kbd dir="ltr">Ctrl+Shift+V</kbd> هست.
4. یه سرور انتخاب کنید یا «استفاده از سریع‌ترین» رو بزنید و وصل بشید.

هنوز ساب ندارید؟ از ربات بگیرید: <span dir="ltr">[@NodelayVpNBot](https://t.me/NodelayVpNBot)</span>

### لینوکس

فایل `NoXray-linux-x64.tar.gz` رو باز کنید و توی پوشه `NoXray` دستور <code dir="ltr">./noxray</code> رو اجرا کنید. برنامه به `libayatana-appindicator3-1` نیاز داره. روی دبیان و اوبونتو اینطوری نصب میشه:

<div dir="ltr">

```bash
sudo apt install libayatana-appindicator3-1
```

</div>

حالت TUN به polkit (`pkexec`) هم نیاز داره و هر بار که باهاش وصل میشید لینوکس رمزتون رو میپرسه.

### اندروید

فایل `NoXray-android.apk` رو باز کنید. اگه گوشی پرسید اجازه نصب از اون منبع رو بدید. بار اول که وصل میشید درخواست VPN رو هم قبول کنید.

### بار اول روی مک

اپل NoXray رو تایید (notarize) نکرده. برای همین بار اول مک میگه نمیتونه برنامه رو بررسی کنه و بازش نمیکنه. برید به <span dir="ltr">System Settings → Privacy &amp; Security</span> و پایین صفحه کنار NoXray روی **Open Anyway** بزنید. فقط همون یه بار لازمه.

با ترمینال هم میشه این هشدار رو برداشت:

<div dir="ltr">

```bash
xattr -dr com.apple.quarantine /Applications/NoXray.app
```

</div>

## بررسی فایل دانلود شده

اگه NoXray رو از جایی غیر از این صفحه گرفتید قبل از اجرا بررسیش کنید. هر نسخه یه فایل `SHA256SUMS.txt` داره که با کلید انتشار NoXray امضا شده و امضاش توی `SHA256SUMS.txt.asc` هست. خود کلید [`noxray-release-key.asc`](noxray-release-key.asc) هست و اثر انگشتش اینه:

<div dir="ltr">

```
BBFE 09CA C5C9 0BE3 5AE4  37D1 7EE2 CD3D 4DD2 DA6D
```

</div>

هر دو فایل رو از همون نسخه دانلود کنید و با کلید بذارید کنار فایلی که گرفتید. بعد اینا رو اجرا کنید:

<div dir="ltr">

```bash
gpg --import noxray-release-key.asc
gpg --verify SHA256SUMS.txt.asc SHA256SUMS.txt
sha256sum -c --ignore-missing SHA256SUMS.txt
```

</div>

`gpg` باید بنویسه <code dir="ltr">Good signature from "NoXray releases"</code> و همون اثر انگشت بالا رو نشون بده. هشدارش که میگه کلید تایید نشده عادیه.

`sha256sum` باید جلوی فایلتون `OK` بنویسه. روی مک به جاش این رو بزنید:

<div dir="ltr">

```bash
shasum -a 256 -c --ignore-missing SHA256SUMS.txt
```

</div>

**اگه چیز دیگه‌ای دیدید یعنی فایل دستکاری شده. اجراش نکنید!**

## خودتون بیلد بگیرید

[Flutter](https://flutter.dev) و [Go](https://go.dev) لازم دارید و روی مک Xcode هم میخواد:

<div dir="ltr">

```bash
cd app
bash tool/bootstrap.sh        # once
bash tool/build_macos.sh --install
```

</div>

این دستور ها هسته Xray خود NoDelay رو از سورس کامپایل میکنن و میذارن داخل `NoXray.app`. بعد برنامه توی <code dir="ltr">/Applications</code> نصب میشه. بیلد ویندوز، لینوکس و اندروید و توضیح بیلد هسته توی [app/README.md](app/README.md) هست (انگلیسی).

## حریم خصوصی

NoXray هیچ اطلاعاتی رو به سیستم دیگه‌ای نمیفرسته مگه اینکه خودتون یا کسی که برنامه رو نصب یا اجرا میکنه مشخصا بخواد. فقط به اینا وصل میشه:

- سرور ها و آدرس ساب هایی که خودتون اضافه میکنید
- سرور های Tailscale (یا سرور کنترل خودتون) فقط وقتی که سرور Tailscale اضافه کنید. اون موقع Tailscale این دستگاه رو مثل بقیه دستگاه های اکانتتون میبینه. لاگ هایی که برنامه خود Tailscale میفرسته توی NoXray نیست
- گیت‌هاب موقع باز شدن برنامه روی ویندوز تا ببینه نسخه جدید اومده یا نه
- گیت‌هاب هفته‌ای یه بار برای آپدیت فایل‌های Geo. این پیش فرضه و از تنظیمات میتونید آدرسشون رو عوض کنید یا آپدیت رو خاموش کنید
- آدرس `https://www.gstatic.com/generate_204` از طریق سرور خودتون و درست بعد از اتصال تا مطمئن بشه ترافیک رد میشه
- سایت های bash.ws، stat.ripe.net، check.torproject.org و proxycheck.io فقط وقتی تست نشت میگیرید

هیچکدوم چیزی بیشتر از یه درخواست معمولی وب از شما نمیگیرن. یعنی چیزایی مثل آدرس IP.

## لایسنس

خود NoXray تحت [لایسنس MIT](LICENSE) هست. هسته Xray داخلش لایسنس Mozilla Public License 2.0 داره و فایل `LICENSE` کنارشه. کتابخونه Tailscale داخل هسته لایسنس BSD 3-Clause داره. Wintun هم لایسنس خودش رو داره.

</div>

<div align="center">

<p dir="rtl">ساخته شده با 🧡 توسط NoDelay<br>
تلگرام: <a dir="ltr" href="https://t.me/NodelayVPN">@NodelayVPN</a></p>

</div>
