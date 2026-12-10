import test from 'node:test';
import assert from 'node:assert/strict';
import {
  hangulMatches, matchesPlayers, matchesTime, parseMinutes, filterGames, titleOf, subNameOf, timeText, playersText,
  parsePath, langFromBrowser, initialGroupOf, sortByName, isNew, genreName, difficultyOf,
} from '../src/lib.js';
import { T, PLAYER_LABEL, TIME_LABEL } from '../src/i18n.js';

test('초성 검색: 자음만·섞어 쓰기·공백·대소문자', () => {
  assert.ok(hangulMatches('스플렌더', 'ㅅㅍㄹㄷ'));
  assert.ok(hangulMatches('루미큐브', 'ㄹ미큐'));
  assert.ok(hangulMatches('Splendor', 'splen'));
  assert.ok(hangulMatches('스플렌더', '스 플'));
  assert.ok(!hangulMatches('스플렌더', 'ㅅㅍㅂ'));
  assert.ok(hangulMatches('아무거나', ''));
  assert.ok(!hangulMatches('가', 'ㄱㄴ'));
});

test('인원 필터는 손님 패드와 같은 규칙', () => {
  assert.ok(matchesPlayers('2인', '2인전용'));
  assert.ok(matchesPlayers('2~2인', '2인전용'));
  assert.ok(!matchesPlayers('2~4인', '2인전용'));
  assert.ok(matchesPlayers('2~4인', '4인이상'));
  assert.ok(!matchesPlayers('2~3인', '4인이상'));
  assert.ok(matchesPlayers('', '4인이상')); // 모르면 통과
  assert.ok(matchesPlayers('2~4인', null));
});

test('시간 필터·분 계산', () => {
  assert.equal(parseMinutes('1시간 30분'), 90);
  assert.equal(parseMinutes('45분'), 45);
  assert.ok(matchesTime('15분', '15분 이하'));
  assert.ok(matchesTime('30분', '15분 ~ 30분'));
  assert.ok(!matchesTime('31분', '15분 ~ 30분'));
  assert.ok(matchesTime('1시간', '30분 ~ 1시간'));
  assert.ok(matchesTime('1시간 30분', '1시간 이상'));
  assert.ok(matchesTime('시간 모름', '15분 이하')); // 0분 = 모름 → 통과
});

const G = [
  { id: 'a', title: '스플렌더', bggName: 'Splendor', players: '2~4인', time: '30분', difficulty: '쉬움', genres: ['전략'], recommended: true, addedAt: Date.now() - 86400000 },
  { id: 'b', title: '루미큐브', bggName: 'Rummikub', players: '2~4인', time: '1시간', difficulty: '보통', genres: ['파티'] },
  { id: 'c', title: 'Catan', players: '3~4인', time: '1시간 30분', difficulty: '보통', genres: ['전략'], staffPick: true },
];

test('filterGames: 탭·장르·검색·난이도 조합 + 이름순(한글 → 영문)', () => {
  const now = Date.now();
  assert.deepEqual(filterGames(G, {}, 'ko', now).map((g) => g.id), ['b', 'a', 'c']); // ㄹ → ㅅ → A
  assert.deepEqual(filterGames(G, { tab: '추천' }, 'ko', now).map((g) => g.id), ['a']);
  assert.deepEqual(filterGames(G, { tab: '알바' }, 'ko', now).map((g) => g.id), ['c']);
  assert.deepEqual(filterGames(G, { tab: 'NEW' }, 'ko', now).map((g) => g.id), ['a']);
  assert.deepEqual(filterGames(G, { genre: '전략' }, 'ko', now).map((g) => g.id), ['a', 'c']);
  assert.deepEqual(filterGames(G, { q: 'ㄹㅁㅋㅂ' }, 'ko', now).map((g) => g.id), ['b']);
  assert.deepEqual(filterGames(G, { q: 'rummi' }, 'en', now).map((g) => g.id), ['b']);
  assert.deepEqual(filterGames(G, { difficulty: '보통', time: '1시간 이상' }, 'ko', now).map((g) => g.id), ['c']);
  assert.deepEqual(filterGames(G, { players: '3인이상' }, 'ko', now).map((g) => g.id), ['b', 'a', 'c']);
  assert.deepEqual(filterGames(G, { q: '없는게임' }, 'ko', now), []);
});

test('이름: 외국어 화면은 영어 이름 그대로, 이름 아래 작은 이름', () => {
  assert.equal(titleOf(G[0], 'ko'), '스플렌더');
  assert.equal(titleOf(G[0], 'ja'), 'Splendor');
  assert.equal(titleOf(G[2], 'zh'), 'Catan'); // 영어 이름 없으면 원래 이름
  assert.equal(subNameOf(G[0], 'ko'), 'Splendor');
  assert.equal(subNameOf(G[0], 'en'), '스플렌더');
  assert.equal(subNameOf(G[2], 'ko'), '');
  assert.equal(subNameOf(G[2], 'en'), ''); // 같은 이름이면 안 보임
});

test('시간·인원 글자 번역 (게임 문서에 번역이 없을 때)', () => {
  const g = { time: '1시간 30분', players: '2~4인' };
  assert.equal(timeText(g, 'ko'), '1시간 30분');
  assert.equal(timeText(g, 'en'), '1h 30min');
  assert.equal(timeText(g, 'zh'), '1小时30分钟');
  assert.equal(timeText(g, 'ja'), '1時間30分');
  assert.equal(playersText(g, 'en'), '2–4 players');
  assert.equal(playersText({ players: '1인' }, 'en'), '1 player');
  assert.equal(playersText(g, 'ja'), '2~4人');
  assert.equal(timeText({ time: '30분', translations: { en: { time: 'half an hour' } } }, 'en'), 'half an hour');
});

test('주소 해석: /s/매장 · /t/매장/번호', () => {
  assert.deepEqual(parsePath('/s/platform6'), { kind: 'list', store: 'platform6', table: null });
  assert.deepEqual(parsePath('/t/Platform6/7/'), { kind: 'table', store: 'platform6', table: 7 });
  assert.equal(parsePath('/t/platform6'), null);
  assert.equal(parsePath('/'), null);
  assert.equal(parsePath('/s/../x'), null);
  assert.equal(parsePath('/t/p6/abc'), null);
});

test('언어 고르기·묶음·NEW·장르·난이도 이름', () => {
  assert.equal(langFromBrowser({ language: 'ko-KR' }), 'ko');
  assert.equal(langFromBrowser({ language: 'zh-TW' }), 'zh');
  assert.equal(langFromBrowser({ language: 'ja' }), 'ja');
  assert.equal(langFromBrowser({ language: 'fr-FR' }), 'en');
  assert.equal(initialGroupOf('까치'), 'ㄱ');
  assert.equal(initialGroupOf('Zombie'), 'A');
  assert.equal(initialGroupOf('7 Wonders'), '#');
  assert.deepEqual(sortByName([{ title: 'b' }, { title: '가' }, { title: '1' }, { title: 'A' }]).map((g) => g.title), ['가', 'A', 'b', '1']);
  assert.ok(isNew({ addedAt: Date.now() - 29 * 86400000 }, Date.now()));
  assert.ok(!isNew({ addedAt: Date.now() - 31 * 86400000 }, Date.now()));
  const cat = { genres: { translations: { en: { 전략: 'Strategy' } } }, difficulty: [{ key: '쉬움', ko: '쉬움', en: 'Easy', zh: '', ja: '', color: '23AC3A', id: 2 }] };
  assert.equal(genreName(cat, '전략', 'en'), 'Strategy');
  assert.equal(genreName(cat, '파티', 'en'), '파티');
  assert.deepEqual(difficultyOf(cat, { difficulty: '쉬움' }, 'zh'), { name: '쉬움', color: '#23AC3A', id: 2 }); // 번역이 비면 한국어
  assert.equal(difficultyOf(cat, { difficulty: '없음' }, 'ko'), null);
});

test('4개 언어 문구가 같은 칸을 다 가짐 (빠진 번역 없음)', () => {
  const ko = Object.keys(T.ko);
  for (const l of ['en', 'zh', 'ja']) assert.deepEqual(Object.keys(T[l]).sort(), [...ko].sort(), `${l} 칸이 다름`);
  for (const l of ['ko', 'en', 'zh', 'ja']) {
    assert.equal(T[l].days.length, 7);
    assert.ok(PLAYER_LABEL(T[l], '2인전용') && PLAYER_LABEL(T[l], '4인이상').includes('4'));
    assert.ok(TIME_LABEL(T[l], '15분 이하'));
  }
});
