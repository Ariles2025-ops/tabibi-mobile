// Lecture des demandes de medicament et des reponses de pharmacies (voir `BesoinMedicament`
// et `ReponsePharmacie`) : prix, statut, disponibilite, nombre de reponses, lieu, dates et tri.

import '../models/besoin_medicament.dart';
import '../models/reponse_pharmacie.dart';
import '../i18n/langue.dart';
import 'dates.dart';
import 'libelles.dart';

/// « 850 DA » ; null si le prix est absent ou negatif.
String? formaterPrix(int? prixDa) =>
    prixDa == null || prixDa < 0 ? null : t('$prixDa DA', '$prixDa دج');

/// « OUVERT » -> « Ouverte », « CLOTURE » -> « Clôturée » (la demande) ;
/// toute autre valeur suit la mise en forme generique ([libelleStatut]).
String libelleStatutBesoin(Object? statut) {
  return switch (statut?.toString().trim().toUpperCase()) {
    'OUVERT' => t('Ouverte', 'مفتوح'),
    'CLOTURE' => t('Clôturée', 'مغلق'),
    _ => libelleStatut(statut),
  };
}

/// « 0 réponse », « 1 réponse », « 3 réponses ».
String libelleReponses(int nombre) =>
    nombre <= 1 ? t('$nombre réponse', '$nombre رد') : t('$nombre réponses', '$nombre ردود');

/// « Disponible » ou « Indisponible ».
String libelleDisponibilite(bool disponible) =>
    disponible ? t('Disponible', 'متوفر') : t('Indisponible', 'غير متوفر');

/// Vrai tant que la demande est ouverte (elle peut encore etre cloturee).
bool estOuvert(BesoinMedicament besoin) => besoin.statut.trim().toUpperCase() == 'OUVERT';

/// « 16 - Alger · Bab Ezzouar » (wilaya du referentiel puis commune) ; la commune est omise si
/// elle est absente.
String lieuBesoin(BesoinMedicament besoin) {
  final wilaya = libelleWilaya(besoin.wilayaCode);
  final commune = besoin.commune;
  return commune == null ? wilaya : '$wilaya · $commune';
}

/// « Publiée le jeu. 4 dec. 09:00 » ; « Clôturée le ... » une fois la demande cloturee ;
/// « Date inconnue » si aucune date n'est lisible.
String dateBesoin(BesoinMedicament besoin) {
  final clotureLe = besoin.clotureLe;
  if (clotureLe != null) {
    return t(
        'Clôturée le ${formaterDateHeure(clotureLe)}', 'أُغلق في ${formaterDateHeure(clotureLe)}');
  }
  final publieLe = besoin.publieLe;
  if (publieLe != null) {
    return t('Publiée le ${formaterDateHeure(publieLe)}', 'نُشر في ${formaterDateHeure(publieLe)}');
  }
  return t('Date inconnue', 'تاريخ غير معروف');
}

/// Date de la reponse formatee (« jeu. 4 dec. 09:00 ») ; « date inconnue » si absente.
String dateReponse(ReponsePharmacie reponse) {
  final repondueLe = reponse.repondueLe;
  return repondueLe == null ? t('date inconnue', 'تاريخ غير معروف') : formaterDateHeure(repondueLe);
}

/// Copie triee de la plus recente a la plus ancienne (`publieLe`) ;
/// les dates absentes sont placees en fin de liste.
List<BesoinMedicament> trierParPublication(List<BesoinMedicament> besoins) {
  final copie = List<BesoinMedicament>.of(besoins);
  copie.sort((a, b) {
    final da = a.publieLe;
    final db = b.publieLe;
    if (da == null) return db == null ? 0 : 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return copie;
}

/// Ligne de détail d'une demande vue par la pharmacie, comme le site : « 16 - Alger · Bab Ezzouar ·
/// Publiée le jeu. 4 dec. 09:00 · 2 réponses » (« Date inconnue » si la date est absente).
String detailBesoinPharmacie(BesoinMedicament besoin) =>
    [lieuBesoin(besoin), dateBesoin(besoin), libelleReponses(besoin.nombreReponses)].join(' · ');

/// Demandes brutes de l'API triées de la plus récente à la plus ancienne (`publieLe`), comme le
/// site ; celles sans date lisible vont en fin de liste.
List<Map<String, dynamic>> trierBesoinsBrutsParPublication(List<Map<String, dynamic>> besoins) {
  final copie = List<Map<String, dynamic>>.of(besoins);
  final dates = {for (final b in copie) b: BesoinMedicament.fromJson(b).publieLe};
  copie.sort((a, b) {
    final da = dates[a];
    final db = dates[b];
    if (da == null) return db == null ? 0 : 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return copie;
}

/// Exemples affichés dans les champs de « Demander un médicament », identiques à ceux du site.
String get exempleMedicamentDawini => t('Ex. Amoxicilline 1 g', 'مثال: أموكسيسيلين 1 غ');
String get exempleCommuneDawini => t('Ex. Bab Ezzouar', 'مثال: باب الزوار');
String get exemplePrecisionDawini => t('Ex. Boîte de 14 comprimés', 'مثال: علبة من 14 قرصًا');

/// Mention sous le formulaire de demande, comme le site.
String get champsObligatoiresDawini => t('* Champs obligatoires.', '* حقول إلزامية.');

/// Phrase d'introduction de la page des demandes de medicaments d'une pharmacie, mot pour mot comme le site.
String get introDemandesPharmacie => t(
    "Demandes de médicaments publiées par les patients de votre wilaya. Répondez en indiquant la disponibilité, le prix et vos précisions : le patient est prévenu, sans que son identité vous soit communiquée.",
    'طلبات الأدوية التي نشرها مرضى ولايتك. ردّ بتحديد التوفّر والسعر وما تريد إضافته: يُبلَّغ المريض دون أن تُكشف لك هويته.');
