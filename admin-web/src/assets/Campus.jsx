// Original landscape for FRB. All geometry is decorative.
const series = (n, fn) => Array.from({ length: n }, (_, i) => fn(i))
function Pine({ x, y, h }) {
  return (
    <g transform={`translate(${x} ${y}) scale(${h / 100})`}>
      <path d="M-1 0v-24h3V0" fill="#3266ac" />
      <path
        d="M0-100 Q-4-95-5-82L-7-78-7-70Q-12-52-10-47L-12-37Q-15-9 0-13Q15-9 11-35L10-43Q12-53 6-74L6-80Z"
        fill="#457bc9"
      />
      <path
        d="M0-100 Q0-73-4-62L-1-68L-3-47L1-56L-1-35L3-42L0-13Q15-9 11-35L10-43Q12-53 6-74L6-80Z"
        fill="#2257a1"
      />
    </g>
  )
}
function Wing({ x, y, n = 6 }) {
  const w = n * 29 + 19
  return (
    <g transform={`translate(${x},${y})`}>
      <path d={`M-8 0L9 -16H${w - 10}L${w + 8} 0Z`} fill="#6095dd" />
      <rect width={w} height="150" fill="#bdd8fa" />
      {[0, 46, 92].map((a) => (
        <g key={a} transform={`translate(0 ${a})`}>
          <rect width={w} height="5" fill="#79abe7" />
          <rect x="-4" width={w + 8} y="-3" height="4" fill="#e1efff" />
          {series(n, (i) => (
            <g key={i} transform={`translate(${i * 29 + 13} 12)`}>
              <rect x="-2" y="-2" width="19" height="28" fill="#eff7ff" />
              <rect width="15" height="26" fill="#598dd3" />
              <path d="M0 26V0H15V4H3V26" fill="#2458a4" />
              <path d="M7.5 0V26M0 9H15" stroke="#c4dfff" strokeWidth="1.5" />
              <path d="M-4 26H19" stroke="#f4faff" strokeWidth="3" />
            </g>
          ))}
        </g>
      ))}
    </g>
  )
}
function Oak({ x, y, s = 1 }) {
  return (
    <g transform={`translate(${x},${y}) scale(${s})`}>
      <path
        d="M-56-57Q-94-66-72-84Q-75-99-52-96Q-46-111-21-108Q-12-120 4-110Q21-112 26-101Q57-107 60-88Q81-85 72-69Q65-59 30-58L0-51Z"
        fill="#6299e7"
      />
      <path
        d="M-75-77Q-60-87-43-79Q-33-76-25-86Q-7-97 6-81Q21-84 33-80Q57-91 73-73Q69-59 29-58L0-51L-56-57Z"
        fill="#316fc6"
      />
      <path
        d="M-4 0L-2-36L-16-56L-45-72L-19-62L-26-77L-12-58L-2-45L4-64L5-80L9-65L36-80L8-58L1-37L4 0Z"
        fill="#1e508e"
      />
    </g>
  )
}
export default function Campus() {
  return (
    <svg aria-hidden="true" className="campus" viewBox="0 0 1450 390" preserveAspectRatio="none">
      <defs>
        <linearGradient id="mount" x2="0" y2="1">
          <stop stopColor="#b8d7fc" />
          <stop offset="1" stopColor="#e2efff" />
        </linearGradient>
        <linearGradient id="mist">
          <stop stopColor="#f1f7ff" stopOpacity="0" />
          <stop offset="1" stopColor="#dfedff" stopOpacity=".5" />
        </linearGradient>
      </defs>
      <g fill="#fff" opacity=".92">
        <path d="M470 131q38-8 53-6q29-22 54-5q37-2 48 10Z" />
        <path d="M21 112q28-14 40-11q32-32 58-3q28-4 55 14Z" />
        <path d="M678 70q26-7 46-9q14-11 34-1l38 10Z" />
      </g>
      <path
        d="M0 207L89 184L195 187L295 209L426 205L515 178L566 168L614 149L646 145L692 126L716 128L743 118L769 134L781 132L886 177L954 189L1040 222L1450 177V390H0Z"
        fill="url(#mount)"
      />
      <path
        d="M568 168L614 149L646 145L692 126L716 128L743 118L769 134L781 132L837 157L783 143L769 146L750 135L778 163L735 137L733 151L724 139L675 172L702 141L627 165L671 143Z"
        fill="#fff"
        opacity=".83"
      />
      <path
        d="M525 205L713 147L654 183L677 179L610 206M740 147L761 178L785 192L765 170L851 203L770 161Z"
        fill="#b5d3f6"
      />
      <path d="M742 112Q731 98 754 93T761 78Q818 83 768 99Q740 99 742 112Z" fill="white" />
      <g fill="none" stroke="#5d8cce" strokeWidth="2.4" strokeLinecap="round">
        {[
          [510, 77],
          [563, 38],
          [590, 60],
          [179, 124],
          [143, 144],
        ].map(([x, y], i) => (
          <path
            key={i}
            transform={`translate(${x} ${y}) rotate(${i % 2 ? 10 : -12}) scale(${i % 2 ? 1 : 0.7})`}
            d="M-10-4Q-4-5 0 2Q5-5 12-4"
          />
        ))}
      </g>
      <path
        d="M0 218Q105 171 240 233T534 235Q722 179 818 211T1000 231Q1157 171 1450 216V390H0Z"
        fill="#bed9fb"
      />
      {series(66, (i) => (
        <g
          key={i}
          transform={`translate(${i * 23} ${261 + 18 * Math.sin(i / 2) - (i % 5) * 4})`}
          fill="#a0c4f1"
        >
          <path d="M0 70V0L14-8L28 0V70Z" />
          <rect x="4" y="6" width="4" height="6" fill="#e0eeff" />
        </g>
      ))}
      <path d="M0 272Q202 202 442 288Q717 321 884 258T1450 276V390H0Z" fill="#91bdf4" />
      {series(31, (i) => (
        <ellipse key={i} cx={i * 49} cy={342 - (i % 4) * 10} rx={54} ry={45 + (i % 3) * 7} fill="#76a8e7" />
      ))}
      <g transform="translate(-18,10)">
        <Pine x={147} y={371} h={184} />
        <Pine x={574} y={360} h={177} />
        <Wing x={149} y={226} />
        <Wing x={431} y={226} />
        <path d="M285 226H335V370H297V245Z M447 226H463L498 370H447Z" fill="#6298df" opacity=".7" />
        <g transform="translate(307,0)">
          <path d="M73 151V55" stroke="#3465a0" strokeWidth="2" />
          <circle cx="73" cy="55" r="3" fill="#3465a0" />
          <path d="M74 59Q83 53 95 59V89Q83 83 74 89Z" fill="#27a684" />
          <path d="M95 59L116 64V94L95 89Z" fill="#fff" />
          <path d="M116 64Q127 67 137 60V90Q127 97 116 94Z" fill="#e76972" />
          <rect x="0" y="185" width="146" height="179" fill="#e4f1ff" />
          <path d="M0 181H146V205H0Z" fill="#8fb9ec" />
          <path d="M-13 185L73 134L159 185Z" fill="#578ed6" />
          <path d="M-8 185L73 140L154 185Z" fill="#eaf4ff" />
          <path d="M11 182L73 148L135 182Z" fill="#a7ccf5" />
          <circle cx="73" cy="168" r="15" fill="white" stroke="#5786c7" strokeWidth="3" />
          <path d="M73 158V168L80 172" fill="none" stroke="#3464ad" strokeWidth="2" />
          <path d="M-13 187H159M-6 198H152M-6 229H152" stroke="#edf7ff" strokeWidth="6" />
          <path d="M-9 192H155M-5 222H151" stroke="#6497d9" strokeWidth="3" />
          <text
            x="73"
            y="219"
            fill="#235395"
            fontSize="13"
            letterSpacing="3"
            textAnchor="middle"
            fontWeight="bold"
          >
            FRB
          </text>
          <rect x="6" y="232" width="134" height="128" fill="#87b3eb" />
          {[0, 1, 2].map((n) => (
            <g key={n} transform={`translate(${n * 43 + 14} 0)`}>
              <rect x="2" y="243" width="27" height="31" fill="#366bb2" stroke="#dfedff" strokeWidth="3" />
              <path d="M15 243V274 M2 255H30" stroke="#cddef9" strokeWidth="2" />
              <path d="M0 360V308A16 16 0 0 1 32 308V360" fill="#26589d" stroke="#eaf5ff" strokeWidth="4" />
              <path d="M16 292V360M0 311H32" stroke="#7ca9e3" strokeWidth="2" />
            </g>
          ))}
          {[1, 45, 89, 133].map((x) => (
            <g key={x} transform={`translate(${x} 0)`} fill="#f3f9ff">
              <rect y="235" width="12" height="119" />
              <rect x="9" width="4" y="235" height="119" fill="#b0d1f6" />
              <path d="M-3 231H16V239H-3ZM-3 346H16V357H-3Z" />
            </g>
          ))}
          <path
            d="M-4 353H150V360H-4ZM-10 362H156V369H-10ZM-16 371H162V378H-16Z"
            fill="#e5f1ff"
            stroke="#87b2e8"
            strokeWidth="2"
          />
        </g>
        <Oak x={63} y={365} s={1.7} />
        <Oak x={678} y={357} s={1.26} />
        <Pine x={112} y={372} h={192} />
        <Pine x={603} y={366} h={151} />
        <Pine x={630} y={365} h={114} />
        <Pine x={748} y={364} h={137} />
      </g>
      {series(42, (i) =>
        i > 7 && i < 13 ? null : (
          <circle
            key={i}
            cx={i * 33}
            cy={373 + 6 * Math.sin(i)}
            r={25 + (i % 4) * 5}
            fill={i % 3 === 0 ? '#3775c9' : '#4e8adb'}
          />
        ),
      )}
      <path d="M0 367Q200 361 302 386L411 386Q560 355 824 372T1450 345V390H0Z" fill="#2664ba" />
      <path d="M0 381L294 382L290 390H0M431 384L681 376L1084 389H440Z" fill="#164c9f" />
    </svg>
  )
}
