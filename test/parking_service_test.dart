import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:boardpad/services/parking_service.dart';

void main() {
  final at = DateTime.utc(2026, 12, 2, 11, 0); // 한국 20:00
  ParkingRequest req(Map<String, dynamic> d) => ParkingRequest.fromMap('r1', {'requestedAt': Timestamp.fromDate(at), ...d});

  test('233차 주차: 기다리는 중 → 30분 지나면 응답 없음', () {
    final r = req({'status': 'waiting', 'note': '흰색 쏘나타'});
    expect(r.open(at.add(const Duration(minutes: 29))), isTrue);
    expect(r.result(at.add(const Duration(minutes: 29))), '기다리는 중');
    expect(r.open(at.add(const Duration(minutes: 31))), isFalse);
    expect(r.result(at.add(const Duration(minutes: 31))), '응답 없음');
    // 방금 보내서 서버 시각을 아직 모름 → 기다리는 중
    expect(const ParkingRequest(id: 'x').open(at), isTrue);
  });

  test('233차 주차: 결과 글', () {
    final now = at.add(const Duration(minutes: 3));
    expect(req({'status': 'answered', 'answer': 'yes', 'text': ''}).result(now), '있음');
    expect(req({'status': 'answered', 'answer': 'no', 'text': '만차'}).result(now), '없음 · 만차');
    expect(req({'status': 'answered', 'answer': 'text', 'text': '지하 2층 한 자리'}).result(now), '지하 2층 한 자리');
    expect(req({'status': 'cancelled'}).result(now), '취소함');
  });

  test('233차 주차: CSV 줄', () {
    final now = at.add(const Duration(hours: 1));
    final answered = req({
      'status': 'answered',
      'answer': 'yes',
      'text': '지하 1층',
      'answeredAt': Timestamp.fromDate(at.add(const Duration(minutes: 4))),
      'answeredBy': 'pad',
      'from': 'web',
      'note': '곧 도착',
    });
    final csv = ParkingService.csv([answered, req({'status': 'waiting'})], now);
    final lines = csv.split('\r\n');
    expect(lines[0], '﻿요청 시각,요청 메모,요청한 곳,결과,답,직접 쓴 글,답한 시각,답한 곳,걸린 시간(분)');
    expect(lines[1], '2026-12-02 20:00,곧 도착,관리자 웹,있음 · 지하 1층,있음,지하 1층,2026-12-02 20:04,매장 패드,4');
    expect(lines[2], '2026-12-02 20:00,,관리자 웹,응답 없음,,,,,');
  });
}
