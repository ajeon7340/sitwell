# Sitwell 1.0.8 (51) — 로컬 출시 후보

2026-12-27 17:02–17:03 CST 기준 App Store Connect의 1.0.7 (47)은 READY_FOR_SALE, 심사는 COMPLETE, 월간과 연간 모두 APPROVED. 한국과 미국 Apple Lookup(entity=software)에서 확인된 1.0.7 설명에는 한 달 무료 체험이 남아 있다. 미국 기본 조회는 1.0.6도 반환해 캐시 차이가 있을 수 있다.

main e067a57과 내부 TestFlight 1.0.7 (50)을 기준으로 버전만 올렸다. project.yml에서 xcodegen generate로 Sitwell.xcodeproj를 생성한다. 기존 Sitwell 2.xcodeproj는 구버전이다. 릴레이 URL은 비워 둔다.

## en-US description

Replace the existing subscription paragraph in full.

Sitwell Premium is an auto-renewing subscription, monthly or yearly. Eligible new subscribers get a two-week free trial on the yearly plan. The monthly plan has no free trial. Payment is charged to your Apple Account when you confirm, or when a free trial ends. The subscription renews unless you cancel at least 24 hours before the current period ends. Manage or cancel it in your Apple Account subscription settings.

## What's New

Your turtle now stays the same size when a banner appears or disappears on Today. Posture sessions now handle brief interruptions more smoothly. Today keeps showing seconds after the first minute, and Live Activity timers are more accurate. Focus Sound transitions are smoother, with more consistent volume across soundscapes. You can also review subscription details from the info button on the Premium screen.

## App Review notes

On an iPhone, connect compatible headphones such as AirPods Pro and allow Motion & Fitness access when prompted. Start posture tracking, briefly switch apps, and return to check session continuity. Headphone motion requires a physical device.

Open Settings and tap the Premium card to compare plans. Tap the info button for subscription details. The yearly plan offers a two-week free trial to eligible subscribers only. The monthly plan has no free trial. The description corrects an outdated reference to a one-month trial. The app reads offer eligibility and duration from StoreKit.

## 승인 전 확인

- 실기기에서 AirPods 세션 중단과 재개, 잠금 화면 타이머, Today 초 표시와 달력 반올림, 다른 앱 오디오 재생 중 음량과 전환을 확인한다.
- 구매 테스트 환경에서 연간 자격별 2주 표시와 미표시, 월간 체험 없음, 구매와 복원을 확인한다. 기존 연간 심사용 이미지의 한 달 표기도 확인하고 필요시 교체 초안을 준비한다.
- 오너가 문구와 실기기 결과를 승인하면 최신 빌드 번호를 재확인하고 별도 승인 범위에서 서명, 업로드, 설명 교체 및 심사 제출을 진행한다.
