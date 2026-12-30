// Trois phrases et ce qu'Ari en fait réellement (vérifié avec l'analyse de l'app).
const phrases = [
  [document.getElementById('said').innerHTML, document.getElementById('task').innerHTML],
  ['« <mark class="when">Aujourd’hui</mark>, je dois <mark class="what">relancer l’imprimeur</mark> <mark class="when">avant 16 heures</mark>. »',
   task('Relancer l’imprimeur', '<span class="when">Aujourd’hui 16:00</span><span class="ask">Quel projet ?</span><span class="plum">Podcast</span><span class="where">Studio</span><span class="green">Personnel</span>')],
  ['« <mark class="when">Vendredi matin</mark>, <mark class="what">réserver la salle</mark> <mark class="where">pour le projet Podcast</mark>. »',
   task('Réserver la salle', '<span class="when">Vendredi 09:00</span><span class="where">Podcast</span>')],
];
function task(name, chips) {
  return `<span class="ring" aria-hidden="true"></span><div><strong>${name}</strong><div class="chips">${chips}</div></div>`;
}
const said = document.getElementById('said'), row = document.getElementById('task');
const buttons = [...document.querySelectorAll('.picks button')];
function show(i) {
  buttons.forEach((b, n) => b.setAttribute('aria-pressed', n === i));
  said.innerHTML = phrases[i][0];
  row.innerHTML = phrases[i][1];
  for (const el of [said, row]) {
    el.classList.remove('play');
    void el.offsetWidth;
    el.classList.add('play');
  }
}
buttons.forEach((b, i) => b.addEventListener('click', () => show(i)));
said.classList.add('play');
row.classList.add('play');
