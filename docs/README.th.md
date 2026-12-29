<p align="center">
  <img src="../Tools/bridge-icon.svg" alt="Bridge" width="104" height="104" />
</p>

<h1 align="center">Bridge (ภาษาไทย)</h1>

<p align="center">
  ตัวเปิดเกม Windows จาก Steam, Epic Games หรือไฟล์ <code>.exe</code> สำหรับ Mac ชิป Apple Silicon
</p>

<p align="center">
  <a href="https://github.com/P-cy/Bridge/releases/latest/download/Bridge-macOS.dmg">
    <img src="https://img.shields.io/badge/%E0%B8%94%E0%B8%B2%E0%B8%A7%E0%B8%99%E0%B9%8C%E0%B9%82%E0%B8%AB%E0%B8%A5%E0%B8%94_Bridge.dmg-v0.1.0-0071E3?style=for-the-badge&logo=apple&logoColor=white" alt="ดาวน์โหลด Bridge.dmg สำหรับ macOS" />
  </a>
  <br />
  <sub>ครั้งแรก macOS จะบล็อกแอปไว้ ให้กด <b>เสร็จสิ้น</b> แล้วไปที่ <b>การตั้งค่าระบบ &gt; ความเป็นส่วนตัวและความปลอดภัย &gt; ยืนยันจะเปิด</b></sub>
</p>

<p align="center">
  <a href="../README.md">English</a> · <strong>ภาษาไทย</strong> · <a href="https://github.com/P-cy/Bridge/releases">หน้า Releases</a> · <a href="../CONTRIBUTING.md">วิธีร่วมพัฒนา</a>
</p>

<p align="center">
  <img src="images/bridge.gif" alt="เลือกเกมใน Bridge แล้วเปิดหน้าปรับภาพ" width="880" />
  <br />
  <sub>หน้าตาแอปจริง ส่วนเกมในภาพเป็นเกมสมมติ</sub>
</p>

---

Bridge เป็นแอปเนทีฟสำหรับ macOS (`Bridge.app`) พร้อมเครื่องมือบรรทัดคำสั่ง (`bridge`) สำหรับรันเกม Windows บน Mac ชิป Apple Silicon ผ่าน Wine 11, DXMT และ Apple D3DMetal โดยตัว Wine สร้างจากซอร์สโค้ดของ [CrossOver](https://www.codeweavers.com/crossover) ที่ [CodeWeavers](https://www.codeweavers.com) เปิดเผยไว้

เมื่อกด **เล่น** Bridge จะรอให้เกมเริ่มทำงานแล้วปิดตัวเอง เหลือแค่ตัวช่วยเล็กๆ ที่คอยปิด Steam หลังเลิกเล่น Steam จะรันแบบเงียบโดยไม่เปิดหน้าร้านค้า ลดความสำคัญของ `steamwebhelper` ระหว่างเล่น และปิดตัวเองหลังจากออกจากเกมเพื่อให้ Steam Cloud ซิงก์เซฟได้ครบ

> [!NOTE]
> **นี่คือเวอร์ชันแรกๆ (`v0.1.0`)** ยังมีอีกหลายเกมที่ไม่มีใครลอง และบางเกมจะเล่นไม่ได้ ถ้าเจอปัญหาให้กด **คัดลอกรายงาน** ในแอปแล้วนำไปแจ้งใน GitHub

## ความต้องการของระบบ

- Mac ชิป Apple Silicon (M1, M2, M3, M4 หรือ M5)
- macOS 15 ขึ้นไป เกม DirectX 12 ต้องใช้ macOS 26 เพราะ Bridge ใช้ D3DMetal เฉพาะรุ่นนั้น ส่วนรุ่นเก่ากว่าเล่นเกม DirectX 10 และ 11 ได้
- พื้นที่ว่างประมาณ 5 GB ไม่รวมตัวเกม
- Rosetta 2 (กดติดตั้งได้จากปุ่มในแอปทันทีเมื่อเปิดครั้งแรก)
- แนะนำหน่วยความจำรวม 16 GB ขึ้นไปสำหรับเกม DirectX 12 และ Unreal Engine 5 ถ้าแรม 8 GB เกมใหญ่ๆ อาจกระตุกมากหรือเปิดไม่ขึ้น

## ดาวน์โหลดและติดตั้ง

### วิธีที่ 1: โหลดไฟล์ `.dmg` (แนะนำ)

1. ดาวน์โหลด **[Bridge-macOS.dmg](https://github.com/P-cy/Bridge/releases/latest/download/Bridge-macOS.dmg)** จากหน้า [GitHub Releases](https://github.com/P-cy/Bridge/releases/latest)
2. เปิดไฟล์แล้วลาก **Bridge** ไปวางใน **Applications**
3. เปิด Bridge ครั้งแรก macOS จะบอกว่าตรวจสอบแอปไม่ได้ ให้กด **เสร็จสิ้น** (อย่ากด *ย้ายไปยังถังขยะ*)
4. ไปที่ **การตั้งค่าระบบ > ความเป็นส่วนตัวและความปลอดภัย** เลื่อนลงมาแล้วกด **ยืนยันจะเปิด** (Open Anyway) ข้างชื่อ Bridge ทำครั้งเดียวพอ

macOS ทำแบบนี้เพราะ Bridge ไม่ได้ส่งให้ Apple รับรอง ซึ่งต้องใช้บัญชีนักพัฒนาแบบเสียเงิน ซอร์สโค้ดทั้งหมดเปิดอยู่ที่นี่ และทุกเวอร์ชันมีค่า SHA-256 ให้ตรวจ ถ้า macOS บอกว่าแอป*เสียหาย* ให้รันคำสั่งนี้ใน Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/Bridge.app
```

> หากต้องการโหลดไฟล์ `.zip` ที่มีสคริปต์ `install.sh` ในตัว สามารถโหลด **[Bridge-macOS.zip](https://github.com/P-cy/Bridge/releases/latest/download/Bridge-macOS.zip)** แตกไฟล์แล้วรัน `sh install.sh` ได้เช่นกัน

### วิธีที่ 2: คำสั่งบรรทัดเดียว

เปิด **Terminal** แล้ววางคำสั่งนี้:

```sh
curl -fsSL https://raw.githubusercontent.com/P-cy/Bridge/main/install.sh | sh
```

สคริปต์จะตรวจสอบ Rosetta 2 ดาวน์โหลดเวอร์ชันล่าสุด ปลดการกักกันไฟล์ของ macOS ติดตั้ง `Bridge.app` ไปที่ `/Applications` เชื่อมคำสั่ง `bridge` แล้วเปิดแอปให้ทันที วิธีนี้ไม่ต้องไปกดยืนยันในการตั้งค่าระบบ

### วิธีที่ 3: สร้างแอปจากซอร์สโค้ด

ต้องมี Xcode หรือ Swift 5.9 ขึ้นไป:

```sh
git clone https://github.com/P-cy/Bridge.git
cd Bridge
./Tools/install-desktop-app.sh
```

## วิธีเริ่มต้นใช้งาน

1. เปิด **Bridge.app** แล้วกด **ติดตั้ง Steam** (หรือรัน `bridge setup` ใน Terminal)
   ระบบจะโหลดไฟล์ประมาณ 350 MB (Wine ตัวแปลงกราฟิก และ Steam) ใช้เวลาไม่กี่นาทีแล้วแต่ความเร็วเน็ต
2. กด **เปิด Steam** ครั้งแรก Steam จะอัปเดตตัวเองก่อน (ประมาณ 256 MB) แล้วหน้าล็อกอินจึงขึ้น ล็อกอินแล้วโหลดเกม Windows ที่ต้องการ
3. เมื่อโหลดเกมเสร็จให้กด **ปิด Steam** ในแอป Bridge เกมจะขึ้นเรียงกันด้านล่างของหน้าต่างเอง
4. เลือกเกมแล้วกด **เล่น** ได้เลย ถ้าอยากปรับกราฟิกก่อน กด **ปรับภาพ** พอเกมขึ้นแล้ว Bridge จะปิดตัวเอง ถ้าเกมเด้ง ให้เปิด Bridge ใหม่ กดรูปเฟือง แล้วเลือก **คัดลอกรายงาน**

ครั้งแรกที่เล่น macOS อาจถามเรื่องไมโครโฟนและอุปกรณ์ในเครือข่าย ทั้งสองอย่างมาจาก Steam และบางเกม กด **ไม่อนุญาต** ได้ ยังเล่นออนไลน์ได้ตามปกติ

ถ้าเกมมีอัปเดต ให้กด **เปิด Steam** รอโหลดเสร็จ แล้วกด **ปิด Steam** ก่อนเล่น

หลังติดตั้งเสร็จ จะมีปุ่ม **+** ต่อจากรูปเกมไว้เพิ่มไฟล์เกม `.exe` ที่ไม่ได้อยู่ใน Steam หรือกดไอคอนเฟือง (**ตัวเลือก**) เพื่อสลับภาษา ไทย/อังกฤษ บังคับปิดเกมที่ค้าง หรือเปิดโฟลเดอร์ Log

## ปลอดภัยไหม แล้วถอนการติดตั้งยังไง

- **รหัสผ่าน Steam:** ล็อกอินในโปรแกรม Steam ตัวจริงของ Valve เลย Bridge ไม่เคยถามรหัสผ่าน
- **ทำไม macOS ถึงเตือน:** แอปนี้ยังไม่ได้เซ็นด้วยใบรับรองแบบเสียเงินของ Apple macOS เลยบล็อกตอนเปิดครั้งแรก ซอร์สโค้ดเปิดให้ดูทั้งหมด จะสร้างแอปเองก็ได้ (วิธีที่ 3)
- **Bridge แก้อะไรในเครื่องบ้าง:** ไฟล์ของ Bridge, Steam และเกมอยู่ใน `~/Library/Application Support/Bridge` นอกนั้นมีแค่ไฟล์ตั้งค่าและแคชเล็กๆ ของ macOS ชื่อ `io.github.p-cy.bridge` และในโฟลเดอร์นั้นมีไฟล์ช่วยของ Steam หนึ่งไฟล์ที่ Bridge เปลี่ยน เพื่อให้หน้าต่าง Steam แสดงผลถูกต้อง ([ซอร์สโค้ด](../Tools/webhelper-wrapper/webhelper_wrapper.c))
- **ลบแค่บางเกม:** กด **เปิด Steam** แล้วถอนการติดตั้งเกมใน Steam
- **ถอนการติดตั้งทั้งหมด:** ปิด Steam ใน Bridge ลาก Bridge จาก Applications ลงถังขยะ แล้วลบโฟลเดอร์ `~/Library/Application Support/Bridge` (ใน Finder กด Shift+Command+G แล้ววางที่อยู่นี้) **เกมที่ลงไว้และเซฟที่ไม่ได้อยู่ใน Steam Cloud จะหายไปด้วย** ถ้าติดตั้งด้วยคำสั่งบรรทัดเดียว ให้ลบลิงก์ `bridge` ใน `/usr/local/bin`, `/opt/homebrew/bin` หรือ `~/.local/bin` ด้วย

## การรองรับเกม

Bridge ไม่ได้ทำมาเพื่อเกมใดเกมหนึ่ง แต่จะดูไฟล์ของแต่ละเกมแล้วเลือกค่าให้ เกมที่ไม่มีในรายชื่อก็เล่นได้เหมือนกัน ส่วนจะลื่นแค่ไหนต้องลอง ใครลองแล้วมาบอกกันได้ ก่อนเปิดเกมระบบจะสแกนไฟล์เกมเพื่อตรวจเวอร์ชัน DirectX, DLSS, Visual C++ Runtime ที่ขาด และระบบกันโกงโดยอัตโนมัติ

> [!NOTE]
> เกมออนไลน์ที่ใช้ระบบ Anti-Cheat ระดับเคอร์เนล (เช่น Valorant, Apex Legends, Fortnite, Destiny 2, PUBG, Rainbow Six Siege, Call of Duty, GTA Online และโหมดออนไลน์ของ Elden Ring) ไม่สามารถเล่นผ่าน Wine บน macOS ได้

### เกมที่เล่นแล้ว

| เกม | AppID | โหมดกราฟิก | หมายเหตุ |
|---|---:|---|---|
| **Palworld** | `1623730` | D3DMetal + MetalFX | `-dx12` มีพรีเซ็ตกราฟิก 3 ระดับและสวิตช์ VSync |
| **Skyrim Special Edition** | `489830` | D3DMetal | มีตัวแก้เด้งตอนเข้าเกมและพรีเซ็ตกราฟิก 3 ระดับ เปิดครั้งแรกเต็มจอพอดีเครื่อง |

**Skyrim บน MacBook Air:** ได้ราว 60 FPS ที่ภาพ Medium พอเล่นไปไม่กี่นาทีแล้วเครื่องร้อนจะเหลือ 50-57 FPS ตอนนี้เราลองเล่นแค่ช่วงเปิดเกม

**Palworld บน Mac แรม 16 GB:** ตอนเริ่มใช้แรมราว 7-9 GB และเคยขึ้นไปราว 15 GB หลังเล่นสองชั่วโมง แล้วเริ่มกระตุก เคยค้างไปหนึ่งครั้ง ตอนนี้ Bridge สั่งให้เกมจองแรมกราฟิกเผื่อน้อยลง ลดได้ราวครึ่ง GB ในการทดสอบสั้นๆ และให้จองพื้นที่สำหรับเอฟเฟกต์เป็นก้อนเล็กลงด้วย ซึ่งอย่างหลังยังไม่ได้ลองในเกม ตัวแปลงกราฟิกไม่คืนแรมหลังฉากสู้หนักๆ จึงยังแนะนำให้เซฟแล้วเปิดเกมใหม่ทุกประมาณ 45 นาที ถ้าแรมใกล้หมด Bridge จะขึ้นข้อความเตือน เกมเคยเด้งตอนเพิ่งเปิดเป็นบางครั้ง ตอนนี้แก้สาเหตุที่เจอในตัวรันเกมแล้ว ถ้ายังเจออีกให้เปิดใหม่แล้วส่งรายงานมา

**GTA V:** ตั้งค่าไว้ให้เปิดโหมดเนื้อเรื่อง แต่เรายังไม่ได้ทดสอบ ส่วน GTA Online เล่นไม่ได้

นอกจากนี้ยังมีไฟล์ตั้งค่าเริ่มต้นสำหรับอีก 13 เกมที่ยังไม่ได้ทดสอบใน [`Sources/BridgeCore/Resources/recipes/`](../Sources/BridgeCore/Resources/recipes/) และรองรับการเพิ่มไฟล์ตั้งค่าเกมเองใน `~/Library/Application Support/Bridge/Recipes/`

## คำสั่ง CLI ที่สำคัญ

```sh
bridge setup                              # ตั้งค่าเครื่องใหม่และติดตั้ง Steam อัตโนมัติ
bridge inspect steam 1623730              # ตรวจวิเคราะห์ไฟล์เกม (DirectX, DLSS, Anti-Cheat, Runtime)
bridge play steam palworld                # เปิดเกมผ่าน Steam แบบประหยัดทรัพยากร
bridge custom add steam /path/Game.exe    # เพิ่มไฟล์เกม Windows (.exe) เข้าคลัง
bridge runtime install steam vcrun2022    # ติดตั้ง Visual C++ 2015–2022 Redistributable
bridge doctor --deep --bottle steam       # ตรวจสอบความร้อน หน่วยความจำ และสถานะระบบ
bridge report steam --copy                # คัดลอกรายงานปัญหาแบบปกปิดชื่อผู้ใช้
bridge metalfx steam on --lod-bias=-0.5   # เปิด MetalFX พร้อมปรับความคมชัด
bridge hud steam on                       # เปิดหรือปิดตัวแสดงเฟรมเรต Metal HUD
bridge snapshot save steam golden         # สำรองการตั้งค่าของ Bridge และเกม
```

ข้อมูลทั้งหมดของ Bridge จัดเก็บไว้ใน `~/Library/Application Support/Bridge/`

## สนับสนุน Wine

Bridge เกิดขึ้นได้เพราะงานของคนอื่น โดยเฉพาะ [CodeWeavers](https://www.codeweavers.com) ที่ร่วมพัฒนา Wine เป็นรายสำคัญ และลงแรงมากเพื่อให้มันใช้บน Mac ได้ เงินที่ใช้ทำงานนี้มาจากการขาย [CrossOver](https://www.codeweavers.com/crossover)

**ถ้าซื้อ CrossOver ไหว อยากให้ซื้อ** มีให้ลองฟรี มีทีมช่วยเหลือจริง และทดสอบเกมมาเยอะกว่า Bridge มาก ส่วน Bridge เป็นงานอดิเรกที่แจกฟรี ไม่มีแอป CrossOver อยู่ข้างใน ไม่ขายอะไร ไม่มีโฆษณาหรือลิงก์ค่าคอมมิชชัน

ขอบคุณ [Wine](https://www.winehq.org) และผู้ร่วมพัฒนาทุกคน ([บริจาค](https://www.winehq.org/donate)), [DXMT](https://github.com/3Shain/dxmt) โดย 3Shain และ [Gcenx](https://github.com/Gcenx) ที่จัดแพ็กเกจ Game Porting Toolkit

ถ้า Bridge มีปัญหา ให้แจ้งที่ [หน้า Issues ของ Bridge](https://github.com/P-cy/Bridge/issues) อย่าส่งไปที่ CodeWeavers หรือ Wine

## สัญญาอนุญาต

- Bridge เผยแพร่ภายใต้สัญญาอนุญาต **GNU General Public License v3.0 (GPLv3)** ดูรายละเอียดเพิ่มเติมใน [LICENSE](../LICENSE) และ [THIRD_PARTY_LICENSES.md](../THIRD_PARTY_LICENSES.md)
- Bridge ไม่ได้แนบหรือแจกจ่ายไฟล์ไบนารี `D3DMetal.framework` ของ Apple บน macOS 26 ขั้นตอนติดตั้งจะโหลด[ชุดที่ Gcenx จัดแพ็กเกจ](https://github.com/Gcenx/game-porting-toolkit)ลงเครื่องผู้ใช้โดยตรง ซึ่งอยู่ภายใต้เงื่อนไขของ Apple ถ้าไม่ต้องการ ให้ติดตั้งด้วย `bridge setup --graphics dxmt` แทน แต่จะเล่นเกม DirectX 12 ไม่ได้
- Bridge เป็นโปรเจกต์อิสระ ไม่เกี่ยวข้องกับ Apple, Valve, Epic Games, Microsoft หรือ CodeWeavers
