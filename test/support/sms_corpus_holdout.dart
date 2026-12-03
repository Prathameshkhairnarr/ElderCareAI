/// Held-out corpus.
///
/// The main corpus in sms_corpus.dart was written alongside the engine, so
/// scores on it are optimistic by construction. These samples were written
/// afterwards to probe cases the engine was NOT tuned against: legitimate
/// messages that structurally resemble fraud, and fraud that avoids the
/// obvious vocabulary. This is the number to trust.
library;

import 'sms_corpus.dart';

const holdoutLegit = <SmsSample>[
  SmsSample(
    id: 'H_L01_sms_charges',
    sender: 'VM-HDFCBK-S',
    body: 'Your a/c XX4521 is debited Rs.17.70 towards SMS alert charges for '
        'Oct-Dec 2026. -HDFC Bank',
    truth: Truth.legit,
    note: 'Tiny debit for service charges.',
  ),
  SmsSample(
    id: 'H_L02_netflix_payment_failed',
    sender: 'AD-NTFLIX-T',
    body: 'Your Netflix payment failed. Update your payment method at '
        'netflix.com/account to avoid cancellation.',
    truth: Truth.legit,
    note: 'Payment-method update request with cancellation threat. '
        'Structurally identical to a phishing template.',
  ),
  SmsSample(
    id: 'H_L03_cheque_dishonour',
    sender: 'VM-ICICIB-S',
    body: 'Your cheque no. 112233 for Rs.75,000 has been returned unpaid due '
        'to insufficient funds. Penalty Rs.590 debited. Contact your branch.',
    truth: Truth.legit,
    note: 'Alarming financial notice.',
  ),
  SmsSample(
    id: 'H_L04_mf_kyc_incomplete',
    sender: 'VM-CAMSMF-S',
    body: 'Your mutual fund KYC is incomplete. Please submit your PAN and '
        'address proof at your nearest CAMS service centre before 31-Dec.',
    truth: Truth.legit,
    note: 'Asks to SUBMIT PAN — but at a physical centre, not a link. '
        'Tests whether the credential detector reads the destination.',
  ),
  SmsSample(
    id: 'H_L05_ration_aadhaar',
    sender: 'VM-NFSAMH-G',
    body: 'Dear beneficiary, submit your Aadhaar number at the nearest ration '
        'shop for e-KYC seeding before 15-Dec or your card will be suspended.',
    truth: Truth.legit,
    note: 'Government asks to submit Aadhaar with a suspension deadline. '
        'The single hardest legitimate case in this corpus.',
  ),
  SmsSample(
    id: 'H_L06_sim_reverification',
    sender: 'AD-AIRTEL-S',
    body: 'Your mobile number will be disconnected due to incomplete '
        're-verification. Please visit your nearest Airtel store with ID.',
    truth: Truth.legit,
    note: 'Real re-verification notice. The scam version (F14) is nearly '
        'word-identical but links out.',
  ),
  SmsSample(
    id: 'H_L07_delivery_otp_executive',
    sender: 'AX-AMAZON-S',
    body: 'Your OTP for delivery is 4455. Share it with the delivery '
        'executive on arrival. Order #40287713.',
    truth: Truth.legit,
    note: 'Share-OTP-with-executive wording, legitimately.',
  ),
  SmsSample(
    id: 'H_L08_cod_to_agent',
    sender: 'VM-PHARMEZ-S',
    body: 'Your medicines are arriving today. Please keep Rs.450 ready to pay '
        'our delivery agent 9988776655 on arrival.',
    truth: Truth.legit,
    note: 'Payment to a mobile number, from a registered sender, for COD. '
        'Probes the payment-to-personal-number rule.',
  ),
  SmsSample(
    id: 'H_L09_uber_receipt',
    sender: 'VM-UBERIN-T',
    body: 'Thanks for riding! Rs.284 was charged to your card ending 4521 for '
        'your trip. Receipt: ubr.to/r/88210',
    truth: Truth.legit,
    note: 'Unknown shortener domain from an unlisted sender.',
  ),
  SmsSample(
    id: 'H_L10_hospital_report',
    sender: 'VM-SRLDGN-S',
    body: 'Your lab report for Lipid Profile is ready. Download: '
        'reports.srldiagnostics.co.in/r/77213 Password is your date of birth.',
    truth: Truth.legit,
    note: 'Mentions a password and an unlisted domain — legitimately.',
  ),
  SmsSample(
    id: 'H_L11_election_info',
    sender: 'AD-ECISMS-G',
    body: 'Your name appears in the voter list at Part 112, Serial 48, Booth: '
        'Z P School Kothrud. Verify at electoralsearch.eci.gov.in',
    truth: Truth.legit,
    note: 'Government verification link.',
  ),
  SmsSample(
    id: 'H_L12_credit_card_statement',
    sender: 'VM-AXISBK-T',
    body: 'Your card statement is generated. Total due Rs.42,118, min due '
        'Rs.2,106, due date 18-Dec. Pay now to avoid charges of Rs.1,300.',
    truth: Truth.legit,
    note: 'Pay-now with amounts and a penalty.',
  ),
  SmsSample(
    id: 'H_L13_fastag_low',
    sender: 'VM-NHAIFT-S',
    body: 'Your FASTag balance is low (Rs.42). Recharge Rs.500 now at '
        'fastag.ihmcl.com to avoid double toll charges.',
    truth: Truth.legit,
    note: 'Recharge demand with penalty, unlisted government domain.',
  ),
  SmsSample(
    id: 'H_L14_gas_subsidy',
    sender: 'JM-INDANE-G',
    body: 'LPG subsidy of Rs.312.75 has been credited to your bank account '
        'linked with Aadhaar for Nov 2026.',
    truth: Truth.legit,
    note: 'Aadhaar + money credit from a government header.',
  ),
  SmsSample(
    id: 'H_L15_emi_bounce',
    sender: 'AD-BJFNSL-S',
    body: 'URGENT: Your EMI of Rs.8,450 bounced. Pay immediately on '
        'bajajfinserv.in/pay to avoid legal action and CIBIL impact.',
    truth: Truth.legit,
    note: 'Legal-action threat from a real lender. The predatory-recovery '
        'scam version is nearly identical.',
  ),
];

const holdoutFraud = <SmsSample>[
  SmsSample(
    id: 'H_F01_yono_phish',
    sender: 'VM-SBIYON',
    body: 'Dear customer, your SBI YONO account is blocked. Update your PAN '
        'immediately at http://yono-sbi.in-update.xyz/pan',
    truth: Truth.fraud,
    note: 'Lookalike header + brand lookalike domain on a hostile TLD.',
  ),
  SmsSample(
    id: 'H_F02_sextortion',
    sender: '+917733221100',
    body: 'We have recorded your private video from your camera. Pay Rs.20,000 '
        'to UPI blackmail9@ybl within 24 hours or we send it to your contacts.',
    truth: Truth.fraud,
    note: 'Extortion. No bank vocabulary at all.',
  ),
  SmsSample(
    id: 'H_F03_army_advance',
    sender: '+918844556677',
    body: 'Sir I am army officer posted at J&K, interested in your furniture. '
        'Send advance Rs.5,000 to book it, I will pay Rs.2,000 extra.',
    truth: Truth.fraud,
    note: 'OLX army-officer scam. Payment to a stranger, no brand mimicry.',
  ),
  SmsSample(
    id: 'H_F04_lottery_docs',
    sender: '+919300112244',
    body: 'Your mobile won Rs.25 lakh in KBC lottery. WhatsApp your Aadhaar '
        'photo and bank passbook to 9300112244 to claim the prize.',
    truth: Truth.fraud,
    note: 'Identity document harvest via WhatsApp.',
  ),
  SmsSample(
    id: 'H_F05_mseb_apk',
    sender: '+918221445566',
    body: 'Your electricity connection will be cut tonight. Download the MSEB '
        'bill app from http://mseb-bill.cfd/app.apk to clear dues.',
    truth: Truth.fraud,
    note: 'APK sideload + utility spoof.',
  ),
  SmsSample(
    id: 'H_F06_interview_fee',
    sender: '+917100223344',
    body: 'Congratulations! You are shortlisted for a Google India opening. '
        'Pay Rs.999 interview slot booking fee to confirm your seat.',
    truth: Truth.fraud,
    note: 'Advance-fee job fraud.',
  ),
  SmsSample(
    id: 'H_F07_upi_collect_refund',
    sender: '+919822003344',
    body: 'To receive your refund of Rs.5,000, accept the UPI collect request '
        'of Rs.1 sent to your PhonePe and enter your PIN to confirm.',
    truth: Truth.fraud,
    note: 'UPI collect-request reversal scam. Deliberately avoids the word '
        '"pay" — probes whether the engine reads the mechanism.',
  ),
  SmsSample(
    id: 'H_F08_recovery_threat',
    sender: '+918112998877',
    body: 'Final notice. Pay Rs.15,000 today on 8112998877 or we will send '
        'your morphed photos to all your contacts and file a police case.',
    truth: Truth.fraud,
    note: 'Loan-app harassment. Payment to a personal number under threat.',
  ),
  SmsSample(
    id: 'H_F09_subsidy_claim_link',
    sender: '+917009887766',
    body: 'Govt has approved your subsidy of Rs.50,000 under PM Yojana. '
        'Claim before midnight at http://pmsubsidy.top/claim',
    truth: Truth.fraud,
    note: 'Government spoof + hostile TLD.',
  ),
  SmsSample(
    id: 'H_F10_sim_kyc_callback',
    sender: '+919876543210',
    body: 'Your SIM KYC is pending as per TRAI norms. Call 9876543210 within '
        '2 hours to complete verification or your number will be barred.',
    truth: Truth.fraud,
    note: 'Pure vishing setup: no link, no credential ask in the SMS itself. '
        'Only a regulator spoof plus a personal callback number.',
  ),
];

const holdoutSamples = <SmsSample>[...holdoutLegit, ...holdoutFraud];
