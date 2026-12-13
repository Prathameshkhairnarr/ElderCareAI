<!-- ╔══════════════════════════════════════════════════════════════════╗ -->
<!-- ║                     ELDERCARE AI  •  README                        ║ -->
<!-- ╚══════════════════════════════════════════════════════════════════╝ -->

<div align="center">

<!-- ░░ ANIMATED HEADER BANNER ░░ -->
<img width="100%" src="https://capsule-render.vercel.app/api?type=waving&color=0:14B8A6,50:3B82F6,100:6366F1&height=230&section=header&text=ElderCare%20AI&fontSize=74&fontColor=ffffff&animation=fadeIn&fontAlignY=36&desc=Because%20every%20elder%20deserves%20digital%20protection&descAlignY=58&descSize=18" />

<!-- ░░ TYPING INTRO ░░ -->
<a href="https://github.com/Prathameshkhairnarr/ElderCareAI">
  <img src="https://readme-typing-svg.demolab.com?font=Poppins&weight=600&size=24&pause=1000&color=2DD4BF&center=true&vCenter=true&width=840&lines=A+digital+guardian+for+Indian+elders+%F0%9F%91%B5%F0%9F%91%B4;Blocks+scam+SMS+%26+fraud+calls+in+real-time;Talks+back+in+Hindi+%E2%80%94+voice-first%2C+elder-friendly;AI+Doctor+%2B+Prescription+Reader+%2B+SOS+%2B+Health;Flutter+%2B+FastAPI+%2B+ML+scam+detection" alt="Typing SVG" />
</a>

<br/>

<!-- ░░ BADGES ░░ -->
<p>
  <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white" />
  <img src="https://img.shields.io/badge/FastAPI-009688?style=for-the-badge&logo=fastapi&logoColor=white" />
  <img src="https://img.shields.io/badge/Python-3776AB?style=for-the-badge&logo=python&logoColor=white" />
  <img src="https://img.shields.io/badge/ML-XGBoost%20%2B%20TF--IDF-FF6F00?style=for-the-badge&logo=scikitlearn&logoColor=white" />
  <img src="https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20Web-14B8A6?style=for-the-badge&logo=android&logoColor=white" />
</p>
<p>
  <img src="https://img.shields.io/github/stars/Prathameshkhairnarr/ElderCareAI?style=social" />
  <img src="https://img.shields.io/github/forks/Prathameshkhairnarr/ElderCareAI?style=social" />
  <img src="https://img.shields.io/github/last-commit/Prathameshkhairnarr/ElderCareAI?style=flat-square&color=14B8A6" />
  <img src="https://img.shields.io/badge/License-All%20Rights%20Reserved-important?style=flat-square" />
</p>

<!-- ░░ QUICK NAV ░░ -->
<p>
  <a href="#-meet-eldercare-ai">About</a> &nbsp;•&nbsp;
  <a href="#-feature-arsenal">Features</a> &nbsp;•&nbsp;
  <a href="#%EF%B8%8F-architecture">Architecture</a> &nbsp;•&nbsp;
  <a href="#-tech-stack">Tech Stack</a> &nbsp;•&nbsp;
  <a href="#-quick-start">Quick Start</a> &nbsp;•&nbsp;
  <a href="#-security--privacy">Security</a>
</p>

</div>

<img src="https://raw.githubusercontent.com/Trilokia/Trilokia/379277808c61ef204768a61bbc5d25bc7798ccf1/bottom_header.svg" width="100%"/>

## 🪄 Meet ElderCare AI

<table border="0">
<tr>
<td width="62%" valign="top">

> **ElderCare AI** ek voice-first, privacy-focused **digital guardian** hai jo Indian elders ko **scam SMS, fraud calls aur suspicious activity** se bachati hai — real-time mein, Hindi mein.

Buzurgon ke liye technology aksar overwhelming hoti hai — aur scammers isi ka faayda uthaate hain. ElderCare AI ek **Flutter app + FastAPI backend + ML scam engine** ko jodti hai, taaki har SMS, call aur reminder pe ek bharosemand saathi nazar rakhe.

Aur sirf suraksha hi nahi — ye ek **AI Doctor**, **prescription reader**, **health monitor**, aur **SOS system** bhi hai, sab kuch ek elder-friendly, bade-font, voice-driven interface mein.

<div>
<img src="https://img.shields.io/badge/🎙️_Voice-first_Hindi-14B8A6?style=flat-square" />
<img src="https://img.shields.io/badge/🛡️_Real--time-Scam_Shield-EF4444?style=flat-square" />
<img src="https://img.shields.io/badge/👨‍👩‍👧_Guardian-Dashboard-3B82F6?style=flat-square" />
<img src="https://img.shields.io/badge/🩺_AI-Doctor-10B981?style=flat-square" />
</div>

</td>
<td width="38%" align="center" valign="top">

<!-- ░░ ANIMATED VIRTUAL PHONE ░░ -->
<img src="assets/eldercare-phone.svg" width="250" alt="ElderCare AI live app preview" />
<br/>
<sub><i>↑ Live in-app preview (animated)</i></sub>

</td>
</tr>
</table>

<div align="center">
<sub>📸 <b>Got screenshots?</b> Drop real app shots into <code>assets/images/</code> and swap the mockup — nothing sells an app like the real thing.</sub>
</div>

<br/>

## 🚀 Feature Arsenal

<table>
<tr>
<td width="50%" valign="top">

### 🛡️ Scam & Fraud Shield
- **Real-time SMS intelligence** — foreground + background dual-isolate listener
- **ML scam detection** — XGBoost + TF-IDF (graceful fallback to GradientBoosting / LogisticRegression)
- Categories: `financial_scam` · `impersonation` · `phishing` · `threat_scam` · `safe`
- Confidence scoring 0–100 + explainable output
- OTP / system-message filtering, hash-based de-duplication
- **Call protection** — fraud-pattern transcript analysis

### 🧠 Dynamic Risk Engine
- Unified scoring core with smooth, duplicate-safe updates
- Live risk indicator on the elder's home screen
- Backend sync throttling + reputation lookups

### 🚨 Emergency SOS
- **Shake-to-SOS** with false-trigger debounce
- One-tap emergency, location + contacts
- Elder-friendly giant activation button

</td>
<td width="50%" valign="top">

### 🎙️ Voice-First Assistant
- Hindi speech-to-text + TTS (Edge `hi-IN-SwaraNeural`, Azure, Google, ElevenLabs fallbacks)
- **Wake word**, intent router, emotion tagging, conversation memory
- Offline command handling + language auto-detect

### 🩺 Health & Care
- **AI Doctor** — symptom chat with medical response parsing
- **Prescription reader** (OCR) + medicine reminders with voice alerts
- Health monitor — heart BPM, pedometer, Google Fit, digital wellbeing
- Medication voice alerts via the Veda TTS pipeline

### 👨‍👩‍👧 Guardian Ecosystem
- **Guardian Dashboard** (Flutter + React web) — monitor loved ones remotely
- **Task assignment** with voice reminders for the elder
- Child/guardian controls, alerts history, elder detail view
- Phone + PIN auth, JWT sessions, role support (Elder / Guardian)

</td>
</tr>
</table>

<div align="center">
<img src="https://readme-typing-svg.demolab.com?font=Poppins&size=17&pause=1200&color=3B82F6&center=true&vCenter=true&width=760&lines=%22KYC+update+karein...%22+%E2%86%92+%F0%9F%9A%AB+Blocked+(98%25+scam);Shake+the+phone+%E2%86%92+%F0%9F%86%98+SOS+sent;%22Dawai+ka+time+ho+gaya%22+%E2%86%92+%F0%9F%92%8A+Voice+reminder;Guardian+sees+everything+%E2%86%92+%F0%9F%91%80+Peace+of+mind" />
</div>

<br/>

## 🏗️ Architecture

```mermaid
flowchart LR
    subgraph Phone["📱 Flutter App (Elder)"]
        SMS[SMS Listener<br/>dual-isolate]
        BG[Background Service<br/>Android 12/13/14]
        VOICE[🎙️ Voice Engine<br/>STT + multi-TTS]
        SOS[🚨 Shake SOS]
        HEALTH[🩺 Health + AI Doctor]
    end

    subgraph API["⚡ FastAPI Backend"]
        AUTH[Auth · JWT]
        ML[🧠 ML Scam Model<br/>XGBoost + TF-IDF]
        RISK[Risk Engine]
        ALERT[Smart Alerts]
        TASKS[Guardian Tasks]
    end

    subgraph Guardian["👨‍👩‍👧 Guardian"]
        GAPP[Flutter Dashboard]
        WEB[React Web Dashboard]
    end

    SMS --> ML
    VOICE --> API
    HEALTH --> API
    ML --> RISK --> ALERT
    SOS --> ALERT
    ALERT --> Guardian
    TASKS --> Phone
    AUTH --- Phone
    AUTH --- Guardian

    classDef p fill:#14B8A6,stroke:#fff,color:#042;
    classDef a fill:#3B82F6,stroke:#fff,color:#fff;
    classDef g fill:#6366F1,stroke:#fff,color:#fff;
    class SMS,BG,VOICE,SOS,HEALTH p;
    class AUTH,ML,RISK,ALERT,TASKS a;
    class GAPP,WEB g;
```

<details>
<summary><b>📂 Click to expand — Project Structure</b></summary>

```
ElderCareAI/
├── lib/                         # 📱 Flutter app
│   ├── screens/                 #    ai_doctor · sms_analyzer · sos · health · guardian …
│   ├── voice/                   #    STT, TTS (edge/azure/google/elevenlabs), intent, wake word
│   ├── services/                #    sms_classifier · risk_score_engine · background_service …
│   ├── widgets/                 #    risk_indicator · sos_button · task_reminder_card
│   └── main.dart
│
├── backend/                     # ⚡ FastAPI
│   ├── routers/                 #    sms · auth · risk · alerts · sos · guardian · tasks · voice
│   ├── services/                #    ml_model (XGBoost) · scam_scoring · risk_service · ai_sms_analyzer
│   ├── schemas/  database/
│   └── main.py
│
├── web_dashboard/               # 🖥️ React guardian dashboard
├── android/  ios/  web/         # 📦 Platform targets
├── assets/                      # 🎨 Logo, phone mockup, carrier headers
└── A_Z_medicines_dataset_of_India.csv   # 💊 Medicine knowledge base
```
</details>

<br/>

## 🛠️ Tech Stack

<div align="center">

<img src="https://skillicons.dev/icons?i=flutter,dart,python,fastapi,sklearn,react,sqlite,postgres&theme=dark" />

<br/><br/>

| Layer | Technology |
|:--|:--|
| 📱 **Mobile** | Flutter · Material · Provider · another_telephony · flutter_background_service |
| 🎙️ **Voice** | speech_to_text · flutter_tts · Edge/Azure/Google/ElevenLabs TTS |
| ❤️ **Sensors** | sensors_plus · pedometer · heart_bpm · health (Google Fit) · geolocator |
| ⚡ **Backend** | FastAPI · SQLAlchemy · Pydantic v2 · Uvicorn · SlowAPI |
| 🧠 **ML** | scikit-learn (TF-IDF + XGBoost / GradientBoosting fallback) |
| 🔐 **Auth** | JWT (python-jose) · bcrypt · passlib |
| 🗄️ **DB** | SQLite (dev) · PostgreSQL (prod-ready) |
| 🖥️ **Web** | React + Vite guardian dashboard |

</div>

<br/>

## ⚡ Quick Start

### ⚙️ Backend (FastAPI)

```bash
cd backend
python -m venv venv
venv\Scripts\activate        # Windows  (source venv/bin/activate on Linux/Mac)
pip install -r ../requirements.txt
uvicorn main:app --reload --port 8001
```
Swagger docs → `http://127.0.0.1:8001/docs`

### 📱 App (Flutter)

```bash
flutter pub get
flutter run        # Android emulator / physical device / Web / Windows
```

> 🔑 Add a `.env` with your backend URL + API keys (see `pubspec.yaml` assets). ML scam model auto-trains/loads on first backend run.

### 🔐 Required Android Permissions
`RECEIVE_SMS` · `READ_SMS` · `FOREGROUND_SERVICE` · `POST_NOTIFICATIONS` · *Ignore Battery Optimization (recommended)* — all used strictly for safety features.

<br/>

## ✅ Status

<table>
<tr><td>✅ SMS dual-isolate listener</td><td>✅ Background service hardened</td><td>✅ Risk scoring engine</td></tr>
<tr><td>✅ ML scam classifier</td><td>✅ Smart alert pipeline</td><td>✅ Guardian task assignment</td></tr>
<tr><td>🚧 Play Store compliance</td><td>🚧 Live call monitoring</td><td>🚧 Cloud deployment</td></tr>
</table>

## 🗺️ Roadmap
- [ ] Real OTP verification &nbsp;•&nbsp; [ ] Live call monitoring &nbsp;•&nbsp; [ ] Biometric login
- [ ] Advanced risk analytics &nbsp;•&nbsp; [ ] Cloud deployment &nbsp;•&nbsp; [ ] Play Store release

<br/>

## 🔐 Security & Privacy
- Passwords hashed with **bcrypt**, JWT-signed tokens, no sensitive plaintext storage
- Permission-gated SMS access, defensive background handling
- Privacy-first: safety processing stays on-device / in your own backend

<br/>

<div align="center">

## 👨‍💻 Author

**Prathamesh Khairnar** · Mobile & AI Product Builder
<p>
  <a href="https://github.com/Prathameshkhairnarr"><img src="https://img.shields.io/badge/GitHub-Prathameshkhairnarr-181717?style=for-the-badge&logo=github" /></a>
</p>

### ⭐ Star History
<a href="https://star-history.com/#Prathameshkhairnarr/ElderCareAI&Date">
  <img src="https://api.star-history.com/svg?repos=Prathameshkhairnarr/ElderCareAI&type=Date" width="600" />
</a>

<br/><br/>
<i>Built with ❤️ for elder safety — kyunki har buzurg digital suraksha ka haqdaar hai. 🇮🇳</i>

</div>

<img width="100%" src="https://capsule-render.vercel.app/api?type=waving&color=0:6366F1,50:3B82F6,100:14B8A6&height=140&section=footer" />


---

## License

Copyright © 2026 Prathamesh Ravindra Khairnar. All rights reserved.

This project is publicly visible for viewing and evaluation only. No permission is granted to copy, modify, distribute, or use it commercially without prior written permission. See [LICENSE](LICENSE) for details.
