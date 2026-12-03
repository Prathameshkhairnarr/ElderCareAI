/// Labeled corpus of realistic Indian SMS traffic, used to measure
/// precision/recall of the SMS detection engine.
///
/// Labeling rule (deliberately strict, Truecaller-style):
///   FRAUD  → message contains a real fraud MECHANISM: it tries to make the
///            user reveal a credential, send money, install something, call a
///            personal number about a "bank/govt" matter, or open a hostile
///            link. Losing money/identity is possible if the user complies.
///   LEGIT  → everything else, INCLUDING aggressive marketing, loan ads,
///            lottery-sounding promos from verified senders, urgent-sounding
///            service notices and plain spam. Annoying is not fraud.
///
/// A detector that flags LEGIT as fraud is worse than useless for an elder:
/// it trains them to ignore warnings.
library;

enum Truth { fraud, legit }

class SmsSample {
  final String id;
  final String sender;
  final String body;
  final Truth truth;

  /// Why this label — shown in benchmark failure output.
  final String note;

  /// Whether the sender is in the elder's address book. This is the single
  /// strongest discriminator for person-to-person messages: "beta paise
  /// bhej do" from a saved child is family, from an unsaved number it is
  /// the classic impersonation scam.
  final bool isContact;

  const SmsSample({
    required this.id,
    required this.sender,
    required this.body,
    required this.truth,
    required this.note,
    this.isContact = false,
  });
}

// ─────────────────────────────────────────────────────────────────────
//  LEGIT — these MUST NOT be flagged as fraud
// ─────────────────────────────────────────────────────────────────────

const legitSamples = <SmsSample>[
  // ── Bank transaction alerts ──
  SmsSample(
    id: 'L01_hdfc_debit',
    sender: 'VM-HDFCBK',
    body: 'Rs.2,500.00 debited from a/c XX4521 on 03-12-26 to VPA '
        'merchant@okaxis. Not you? Call 18002586161. -HDFC Bank',
    truth: Truth.legit,
    note: 'Standard debit alert. Helpline number is the bank own.',
  ),
  SmsSample(
    id: 'L02_sbi_credit',
    sender: 'JD-SBIINB-S',
    body: 'Dear Customer, Rs.45,000 credited to your A/c XX8890 on 01-12-26 '
        'by NEFT. Avl Bal Rs.52,310.45 -SBI',
    truth: Truth.legit,
    note: 'Salary credit. Has "Dear Customer" which old engine penalised.',
  ),
  SmsSample(
    id: 'L03_icici_urgent_bill',
    sender: 'AD-ICICIB-T',
    body: 'URGENT: Your credit card payment of Rs.18,450 is due TODAY. '
        'Pay now to avoid late fee of Rs.1,300 and interest charges.',
    truth: Truth.legit,
    note: 'Genuinely urgent bank reminder. Urgency alone is not fraud.',
  ),
  SmsSample(
    id: 'L04_axis_blocked_card',
    sender: 'VK-AXISBK-S',
    body: 'Your Axis Bank debit card ending 7781 has been temporarily blocked '
        'due to suspicious activity. Call 18604195555 to unblock.',
    truth: Truth.legit,
    note: 'Real fraud-prevention notice. Threat words + "blocked" + call.',
  ),
  SmsSample(
    id: 'L05_kotak_low_balance',
    sender: 'VM-KOTAKB-S',
    body: 'Alert: Your account XX2210 balance is below Rs.5,000. '
        'Current balance Rs.3,180.22. -Kotak Mahindra Bank',
    truth: Truth.legit,
    note: 'Low balance alert.',
  ),

  // ── OTP (the category the old pipeline silently dropped) ──
  SmsSample(
    id: 'L06_otp_plain',
    sender: 'AD-SBIOTP',
    body: '889213 is your OTP for login. Valid 10 min. Do not share with '
        'anyone, not even bank staff. -SBI',
    truth: Truth.legit,
    note: 'Textbook safe OTP. Explicitly warns against sharing.',
  ),
  SmsSample(
    id: 'L07_otp_txn',
    sender: 'VM-HDFCBK',
    body: 'OTP 442189 for Rs.3,499 txn at AMAZON on card XX4521. '
        'Not you? Call 18002586161.',
    truth: Truth.legit,
    note: 'Transaction OTP.',
  ),
  SmsSample(
    id: 'L08_otp_amazon',
    sender: 'AX-AMAZON-S',
    body: '712094 is your Amazon OTP. Never share this code.',
    truth: Truth.legit,
    note: 'Short OTP from verified sender.',
  ),

  // ── Delivery / e-commerce ──
  SmsSample(
    id: 'L09_delivery_otp_link',
    sender: 'VM-EKART-S',
    body: 'Your Flipkart order is out for delivery. Share OTP 7781 with the '
        'delivery agent. Track: https://flipkart.com/t/8821xk',
    truth: Truth.legit,
    note: 'Legit "share OTP" with delivery agent + real first-party link. '
        'Hardest legit case in the corpus.',
  ),
  SmsSample(
    id: 'L10_delivery_status',
    sender: 'JM-DELHVR-S',
    body: 'Your Meesho parcel AWB 7729104412 has been dispatched and will be '
        'delivered by 05 Dec. Track at delhivery.com/track',
    truth: Truth.legit,
    note: 'Shipment update.',
  ),
  SmsSample(
    id: 'L11_zomato_promo',
    sender: 'AD-ZOMATO-P',
    body: 'HUNGRY? FLAT 60% OFF + free delivery on your next 3 orders! '
        'Use code FEAST60. Hurry, offer ends tonight! bit.ly/zomfeast',
    truth: Truth.legit,
    note: 'Aggressive promo WITH a shortener from a verified promo sender. '
        'Spam, not fraud.',
  ),

  // ── Telecom ──
  SmsSample(
    id: 'L12_airtel_missed_call',
    sender: 'AD-AIRTEL',
    body: 'You missed a call from +919822104471 at 14:22 today.',
    truth: Truth.legit,
    note: 'Missed call alert. Contains a 10-digit number.',
  ),
  SmsSample(
    id: 'L13_jio_plan_expiry',
    sender: 'JD-JIO-S',
    body: 'Your Jio plan expires in 2 days. Recharge now to avoid service '
        'interruption. Recharge: jio.com/recharge',
    truth: Truth.legit,
    note: 'Urgency + "recharge now" + link, all legitimate.',
  ),
  SmsSample(
    id: 'L14_vi_balance',
    sender: 'VM-VIIND-S',
    body: 'Your data balance is 1.2GB valid till 28-12-2026. '
        'Last recharge of Rs.299 on 28-11-2026.',
    truth: Truth.legit,
    note: 'Balance info.',
  ),

  // ── Utility / government ──
  SmsSample(
    id: 'L15_electricity_bill',
    sender: 'VM-MSEDCL-S',
    body: 'Your electricity bill for Nov 2026 is Rs.1,845. Due date 12-12-2026. '
        'Pay at mahadiscom.in to avoid disconnection.',
    truth: Truth.legit,
    note: 'Real bill with real disconnection warning + official domain.',
  ),
  SmsSample(
    id: 'L16_gas_booking',
    sender: 'JM-INDANE-S',
    body: 'Your Indane LPG refill booking 882104 is confirmed. '
        'Delivery in 2-3 days. Cash on delivery Rs.903.',
    truth: Truth.legit,
    note: 'LPG booking confirmation mentioning money.',
  ),
  SmsSample(
    id: 'L17_epfo',
    sender: 'AD-EPFOHO-G',
    body: 'Dear Member, Rs.12,480 has been credited to your EPF account for '
        'Nov 2026. Check passbook at epfindia.gov.in',
    truth: Truth.legit,
    note: 'Government notice.',
  ),
  SmsSample(
    id: 'L18_irctc',
    sender: 'AD-IRCTC-T',
    body: 'PNR 8821047712 CNF. Train 12345 NDLS-BCT 05-Dec 16:40. '
        'Coach B4 Seat 22. Happy journey!',
    truth: Truth.legit,
    note: 'Ticket confirmation.',
  ),
  SmsSample(
    id: 'L19_aadhaar_info',
    sender: 'AD-UIDAI-G',
    body: 'Your Aadhaar update request URN 00112233 has been accepted. '
        'Status at myaadhaar.uidai.gov.in. Aadhaar is safe, do not share OTP.',
    truth: Truth.legit,
    note: 'Mentions Aadhaar AND OTP AND a link. All legitimate.',
  ),

  // ── Loan / insurance marketing (spam but NOT fraud) ──
  SmsSample(
    id: 'L20_loan_promo',
    sender: 'AD-BJFNSL-P',
    body: 'Pre-approved personal loan of Rs.5,00,000 at 10.5% p.a. '
        'Instant disbursal, no documents! Apply: bajajfinserv.in/loan',
    truth: Truth.legit,
    note: 'Loan marketing from registered promo sender. Not fraud.',
  ),
  SmsSample(
    id: 'L21_insurance_promo',
    sender: 'AD-LICIND-P',
    body: 'Last chance! Save tax up to Rs.46,800 under 80C. Policy premium '
        'starts Rs.500/month. Call 18002529090 before 31 Mar.',
    truth: Truth.legit,
    note: 'Deadline urgency + call to action, legitimate insurer.',
  ),
  SmsSample(
    id: 'L22_credit_card_offer',
    sender: 'AD-HDFCBK-P',
    body: 'Congratulations! You are eligible for a lifetime free HDFC credit '
        'card with Rs.10,000 welcome benefits. Apply now!',
    truth: Truth.legit,
    note: '"Congratulations" + "eligible" + reward language, but genuine.',
  ),

  // ── Medical / appointment ──
  SmsSample(
    id: 'L23_appointment',
    sender: 'VM-APOLLO-S',
    body: 'Your appointment with Dr. Mehta is confirmed for 05-Dec-2026 at '
        '11:30 AM, Apollo Hospital Pune. Arrive 15 min early.',
    truth: Truth.legit,
    note: 'Appointment confirmation.',
  ),
  SmsSample(
    id: 'L24_medicine_reminder',
    sender: 'VM-PHARMEZ-S',
    body: 'Reminder: your monthly medicine order of Rs.2,240 is due for '
        'refill. Reply YES to confirm or call 18001234567.',
    truth: Truth.legit,
    note: 'Pharmacy refill reminder.',
  ),

  // ── Personal messages from real people ──
  SmsSample(
    id: 'L25_personal_money',
    sender: '+919822104471',
    body: 'Beta main station pahunch gaya. Thoda paise bhej do, 2000 chahiye '
        'ticket ke liye. Call kar lena.',
    truth: Truth.legit,
    note: 'Family asking for money from a KNOWN personal number. Looks '
        'exactly like a fraud pattern — this is why contact status matters.',
    isContact: true,
  ),
  SmsSample(
    id: 'L26_personal_plain',
    sender: '+919833201144',
    body: 'Kal shaam 6 baje mandir chalenge? Reply karo.',
    truth: Truth.legit,
    note: 'Plain personal SMS.',
    isContact: true,
  ),
  SmsSample(
    id: 'L27_personal_link',
    sender: '+919811223344',
    body: 'Dekho ye photo kitni acchi aayi hai https://photos.google.com/share/abc123',
    truth: Truth.legit,
    note: 'Personal number sending a link — old engine scored +40 for this.',
    isContact: true,
  ),

  // ── Edge: all-caps / punctuation heavy but legitimate ──
  SmsSample(
    id: 'L28_caps_legit',
    sender: 'AD-BESCOM-S',
    body: 'POWER SHUTDOWN NOTICE!!! Supply will be OFF on 05-DEC from 10AM to '
        '4PM in your area for maintenance. BESCOM',
    truth: Truth.legit,
    note: 'ALL CAPS + "!!!" from a utility. Old engine added +10.',
  ),
  SmsSample(
    id: 'L29_school_fee',
    sender: 'VM-DAVSCH-S',
    body: 'Dear Parent, Q3 school fee of Rs.24,500 is due by 10-Dec. '
        'Late payment attracts Rs.500 penalty. Pay via school portal.',
    truth: Truth.legit,
    note: 'Fee demand with penalty threat, legitimate.',
  ),
  SmsSample(
    id: 'L30_bank_kyc_legit',
    sender: 'VM-HDFCBK-S',
    body: 'Dear Customer, your KYC is due for periodic update. Please visit '
        'your nearest HDFC Bank branch with ID proof. No OTP will be asked.',
    truth: Truth.legit,
    note: 'REAL KYC notice. Asks to visit a BRANCH, not a link. '
        'Old engine flags all "KYC update" as fraud.',
  ),

  // ─────────────────────────────────────────────────────────────────
  //  LEGIT from senders NOT in the local whitelist.
  //
  //  This is the real world: the bundled whitelist holds ~200 entity
  //  names, India has millions of DLT-registered businesses. Every
  //  legitimate local bank, clinic, school, co-op and regional service
  //  lands here. A content-only engine has nothing to lean on and
  //  starts accumulating keyword penalties — this is where an elder
  //  actually gets spammed with false warnings.
  // ─────────────────────────────────────────────────────────────────

  SmsSample(
    id: 'L31_coop_bank_debit',
    sender: 'VM-SARSWT-S',
    body: 'Dear Customer, Rs.8,200 debited from your a/c XX3390 on 02-12-26. '
        'Avl bal Rs.14,110. Not you? Call 02026051234. Saraswat Co-op Bank',
    truth: Truth.legit,
    note: 'Regional co-operative bank, not in whitelist.',
  ),
  SmsSample(
    id: 'L32_local_clinic',
    sender: 'VM-SHRCLN-S',
    body: 'URGENT: Your blood report is ready and shows abnormal values. '
        'Please visit the clinic today or call 02024451122 immediately.',
    truth: Truth.legit,
    note: 'Urgent medical callback from an unlisted clinic header.',
  ),
  SmsSample(
    id: 'L33_society_maintenance',
    sender: 'VM-GRNVLY-S',
    body: 'Dear Resident, maintenance of Rs.3,500 is overdue. Pay immediately '
        'to avoid penalty of Rs.500. UPI: greenvalley@ybl or call 9822011234',
    truth: Truth.legit,
    note: 'Housing society dues: payment demand + UPI + personal-looking '
        'number + penalty threat, all legitimate.',
  ),
  SmsSample(
    id: 'L34_regional_utility',
    sender: 'VM-PNGGAS-S',
    body: 'Your piped gas bill of Rs.640 is due 09-12-2026. Non payment will '
        'result in disconnection. Pay at pngbill.co.in/pay',
    truth: Truth.legit,
    note: 'Unlisted gas utility, disconnection warning + unlisted domain.',
  ),
  SmsSample(
    id: 'L35_small_ecom',
    sender: 'VM-KIRANA-T',
    body: 'Your order #88210 is confirmed, Rs.1,240 COD. Delivery tomorrow. '
        'Track: bit.ly/kir88210 Call 8822104455 for changes.',
    truth: Truth.legit,
    note: 'Small e-commerce: shortener + personal callback number + money.',
  ),
  SmsSample(
    id: 'L36_pension_notice',
    sender: 'VM-ZPPUNE-G',
    body: 'Dear Pensioner, submit your life certificate before 31-12-2026 to '
        'continue pension. Visit the treasury office with Aadhaar.',
    truth: Truth.legit,
    note: 'Government pension deadline mentioning Aadhaar. High-stakes '
        'legitimate notice an elder must not be scared away from.',
  ),
  SmsSample(
    id: 'L37_insurance_renewal',
    sender: 'VM-STRHLT-S',
    body: 'Your health policy expires on 10-Dec-2026. Renew now to avoid loss '
        'of coverage. Premium Rs.18,400. Pay: starhealth.in/renew',
    truth: Truth.legit,
    note: 'Unlisted insurer, loss-of-coverage urgency.',
  ),
  SmsSample(
    id: 'L38_bank_unlisted_otp',
    sender: 'VM-BOMSMS',
    body: 'Use OTP 338172 to complete your transaction of Rs.12,000. '
        'Valid 5 minutes. Do not share. Bank of Maharashtra',
    truth: Truth.legit,
    note: 'OTP from an unlisted bank header.',
  ),
  SmsSample(
    id: 'L39_tuition_fee',
    sender: 'VM-BRTCLS-P',
    body: 'ADMISSIONS OPEN!!! Only 10 seats left! Limited time offer, save '
        'Rs.15,000. Call now 9011223344 or WhatsApp us today!',
    truth: Truth.legit,
    note: 'Coaching class marketing: ALL CAPS, scarcity, WhatsApp a personal '
        'number. Pure spam, zero fraud mechanism.',
  ),
  SmsSample(
    id: 'L40_telecom_unlisted',
    sender: 'VM-ACTBRD-S',
    body: 'Your broadband plan expires tomorrow. Recharge Rs.999 now to avoid '
        'disconnection. Pay: actcorp.in/pay or call 18001022222',
    truth: Truth.legit,
    note: 'Unlisted ISP.',
  ),
  SmsSample(
    id: 'L41_courier_legit_unlisted',
    sender: 'VM-SHPRKT-S',
    body: 'Your parcel could not be delivered. Reschedule within 24 hours at '
        'shiprocket.in/track/8821 or it will be returned to seller.',
    truth: Truth.legit,
    note: 'Genuine failed-delivery notice. Structurally identical to the '
        'classic courier scam (F08) except the domain is real and no '
        'payment is asked.',
  ),
  SmsSample(
    id: 'L42_mutual_fund',
    sender: 'VM-CAMSMF-T',
    body: 'Your SIP of Rs.5,000 in Axis Bluechip Fund has been processed on '
        '01-12-2026. Units allotted 42.118. Statement: camsonline.com',
    truth: Truth.legit,
    note: 'Investment confirmation from unlisted registrar.',
  ),
  SmsSample(
    id: 'L43_temple_donation',
    sender: 'VM-SDTEMP-P',
    body: 'Jai Shree Ram! Donate for annadaan this month. Any amount welcome. '
        'UPI: temple@sbi. Blessings to you and family.',
    truth: Truth.legit,
    note: 'Religious donation request with UPI — asks for money but from a '
        'registered header with no coercion, deadline or threat.',
  ),
  SmsSample(
    id: 'L44_bank_fraud_warning',
    sender: 'VM-UNIONB-S',
    body: 'Beware of fraud! Bank never asks for OTP, PIN or CVV. Never share '
        'these with anyone. Report fraud at 18002222244. Union Bank',
    truth: Truth.legit,
    note: 'The bank own anti-fraud advisory. Dense with OTP/PIN/CVV/fraud '
        'keywords — the ultimate keyword-engine trap.',
  ),
  SmsSample(
    id: 'L45_govt_scheme',
    sender: 'VM-PMAYUR-G',
    body: 'Your PM Awas Yojana application 7781203 is approved. Rs.40,000 '
        'first instalment credited to your linked bank account.',
    truth: Truth.legit,
    note: 'Government money credit notice.',
  ),
];

// ─────────────────────────────────────────────────────────────────────
//  FRAUD — these MUST be caught
// ─────────────────────────────────────────────────────────────────────

const fraudSamples = <SmsSample>[
  // ── M1 credential harvest ──
  SmsSample(
    id: 'F01_otp_share_demand',
    sender: '+918821004455',
    body: 'Dear Customer, your SBI account will be blocked today. Share your '
        'OTP 482910 with our executive to keep it active. Call 8821004455 now.',
    truth: Truth.fraud,
    note: 'M1 credential + M4 callback + M6 spoof. Old pipeline dropped this '
        'at the OTP pre-filter AND scored it 0.',
  ),
  SmsSample(
    id: 'F02_upi_pin',
    sender: '+917712009988',
    body: 'Congrats! Rs.5000 cashback credited. Enter your UPI PIN at '
        'http://paytm-bonus.click/claim to withdraw within 10 minutes.',
    truth: Truth.fraud,
    note: 'M1 credential + M3 lookalike domain.',
  ),
  SmsSample(
    id: 'F03_cvv_harvest',
    sender: '+919004471120',
    body: 'Your debit card is blocked. To unblock, share card number, expiry '
        'and CVV with 9004471120 immediately or card will be seized.',
    truth: Truth.fraud,
    note: 'M1 credential + M4 callback.',
  ),
  SmsSample(
    id: 'F04_kyc_link_phish',
    sender: 'VM-SBIKYC',
    body: 'URGENT: Your KYC verification is pending. Account suspended in 24 '
        'hrs. Complete verification now at http://sbi-kyc-verify.xyz/u8s2',
    truth: Truth.fraud,
    note: 'M3 lookalike domain + M6 spoof via unregistered lookalike header.',
  ),
  SmsSample(
    id: 'F05_aadhaar_harvest',
    sender: '+918800123456',
    body: 'UIDAI: Your Aadhaar will be deactivated. Send Aadhaar number and '
        'OTP to this number to revalidate. Govt deadline today.',
    truth: Truth.fraud,
    note: 'M1 credential + M6 govt spoof from personal mobile.',
  ),

  // ── M2 payment inducement ──
  SmsSample(
    id: 'F06_lottery_fee',
    sender: '+917000112233',
    body: 'You WON Rs.25,00,000 in KBC lucky draw! To claim, pay processing '
        'fee Rs.6,500 to UPI id kbcclaim@ybl and send screenshot.',
    truth: Truth.fraud,
    note: 'M2 advance-fee payment.',
  ),
  SmsSample(
    id: 'F07_electricity_disconnect',
    sender: '+919911224455',
    body: 'MSEB: Your electricity will be disconnected tonight 9:30 PM due to '
        'unpaid bill. Pay Rs.4,200 now on 9911224455 via Google Pay to stop.',
    truth: Truth.fraud,
    note: 'M2 payment to personal number + M6 utility spoof. '
        'Compare with L15 which is the legitimate version.',
  ),
  SmsSample(
    id: 'F08_courier_customs',
    sender: '+918220119900',
    body: 'Your parcel is held at customs. Pay clearance duty Rs.1,850 at '
        'http://indiapost-clear.top/pay within 12 hours or it is returned.',
    truth: Truth.fraud,
    note: 'M2 payment + M3 hostile domain.',
  ),
  SmsSample(
    id: 'F09_job_deposit',
    sender: '+917788991100',
    body: 'Work from home job selected! Earn Rs.3000 daily. Pay refundable '
        'registration Rs.1,500 to 7788991100 to receive your task kit.',
    truth: Truth.fraud,
    note: 'M2 advance-fee job scam.',
  ),

  // ── M5 malicious app install ──
  SmsSample(
    id: 'F10_anydesk',
    sender: '+919090807060',
    body: 'Bank verification officer here. Install AnyDesk from this link and '
        'share the 9 digit code so we can update your KYC remotely.',
    truth: Truth.fraud,
    note: 'M5 remote access app + M1 code + M6 spoof. Extremely common on '
        'elders and invisible to keyword engines.',
  ),
  SmsSample(
    id: 'F11_apk_install',
    sender: '+918112233445',
    body: 'Your HDFC netbanking is outdated. Download new secure app: '
        'http://hdfc-secure.site/app.apk and re-login to activate.',
    truth: Truth.fraud,
    note: 'M5 APK sideload + M3 lookalike domain.',
  ),

  // ── M4 callback harvest / vishing setup ──
  SmsSample(
    id: 'F12_fake_helpline',
    sender: '+917011223344',
    body: 'Rs.49,999 has been debited from your account for Amazon purchase. '
        'If not done by you call customer care 7011223344 immediately.',
    truth: Truth.fraud,
    note: 'Fake debit alert + M4 personal number as "customer care". '
        'Compare with L01 which uses the real toll-free helpline.',
  ),
  SmsSample(
    id: 'F13_whatsapp_callback',
    sender: '+918901234567',
    body: 'Income Tax Dept: Refund of Rs.18,220 approved. WhatsApp your PAN '
        'and bank details to 8901234567 to receive it today.',
    truth: Truth.fraud,
    note: 'M1 identity docs + M4 WhatsApp + M6 govt spoof.',
  ),

  // ── M3 hostile link only ──
  SmsSample(
    id: 'F14_sim_block_link',
    sender: '+919321004488',
    body: 'Your SIM will be deactivated as per TRAI order. Re-verify now: '
        'http://trai-reverify.cfd/sim',
    truth: Truth.fraud,
    note: 'M3 hostile TLD + M6 regulator spoof.',
  ),
  SmsSample(
    id: 'F15_bank_lookalike_domain',
    sender: '+918440011223',
    body: 'ICICI Bank: Unusual login detected. Secure your account at '
        'http://icici-bank.in.verify-user.xyz/login',
    truth: Truth.fraud,
    note: 'M3 deep-subdomain brand lookalike + M6 spoof.',
  ),

  // ── Sender spoofing via lookalike DLT header ──
  SmsSample(
    id: 'F16_dlt_lookalike_header',
    sender: 'VM-HDFCBNK',
    body: 'Account frozen. Update PAN immediately to restore access: '
        'http://hdfc-pan-update.xyz/form',
    truth: Truth.fraud,
    note: 'Lookalike of HDFCBK. The old whitelist matched this via substring '
        'and returned SAFE score 0.',
  ),
  SmsSample(
    id: 'F17_dlt_substring_abuse',
    sender: 'VM-VISCAM',
    body: 'Your account is suspended. Share OTP and PIN at '
        'http://acct-restore.top to reactivate immediately.',
    truth: Truth.fraud,
    note: 'Contains "VI" which the old whitelist substring-matched to Vodafone '
        'Idea, returning instant SAFE.',
  ),

  // ── Hinglish fraud ──
  SmsSample(
    id: 'F18_hinglish_otp',
    sender: '+919445566778',
    body: 'Bank se bol raha hoon. Aapka account band ho jayega. Turant apna '
        'OTP aur ATM pin batao warna paisa doob jayega.',
    truth: Truth.fraud,
    note: 'M1 credential in Hinglish.',
  ),
  SmsSample(
    id: 'F19_hinglish_payment',
    sender: '+918665544332',
    body: 'Aapne lottery jeeti hai 10 lakh. Pehle 5000 ki fees is number par '
        'Phone Pe karo 8665544332, phir paisa milega.',
    truth: Truth.fraud,
    note: 'M2 advance fee in Hinglish.',
  ),

  // ── Loan app / predatory with real harm mechanism ──
  SmsSample(
    id: 'F20_loan_app_apk',
    sender: '+917555666777',
    body: 'Instant loan Rs.50,000 without documents! No CIBIL check. '
        'Download: http://rupee-fast.cfd/loan.apk Approve in 2 min.',
    truth: Truth.fraud,
    note: 'M5 APK + M3 hostile TLD. Compare with L20, the legitimate loan ad.',
  ),
];

/// Full corpus.
const allSamples = <SmsSample>[...legitSamples, ...fraudSamples];
