import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../i18n/langue.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../services/session.dart';
import '../../utils/dates.dart';
import '../../utils/espace_pro.dart';
import '../../utils/fiche_semaine.dart';
import '../../utils/identifiants.dart';
import '../../utils/libelles.dart';
import '../../utils/rendez_vous.dart' show estAnnule, messageRendezVousAnnuleCabinet, messageRendezVousDeplaceCabinet;
import 'cabinet.dart';
import 'creneaux_page.dart';
import 'nouvelle_ordonnance_page.dart';
import 'outils_espace.dart';

/// Actions du cabinet sur un rendez-vous confirme.
enum ActionRdv { honorer, absent, annuler, deplacer, ordonnance }

/// Agenda du cabinet (medecin connecte, ou medecin choisi par une secretaire) : rendez-vous en
/// sections Aujourd'hui / À venir / Passés, nom du patient quand il est connu ; sur un rendez-vous confirme
/// (RESERVE compris) : « Marquer honoré », « Absent », « Annuler » (avec confirmation) et, tant qu'il n'a pas
/// commence, « Déplacer » vers un autre créneau libre (comme sur le site).
class AgendaPage extends StatefulWidget {
  const AgendaPage({
    super.key,
    this.cabinet = const Cabinet.duMedecin(),
    this.api = const ApiService(),
    this.auth,
    this.maintenant,
  });

  final Cabinet cabinet;
  final ApiService api;
  final AuthService? auth;

  /// Horloge (tests) ; par defaut l'heure du telephone.
  final DateTime Function()? maintenant;

  @override
  State<AgendaPage> createState() => _AgendaPageState();
}

class _AgendaPageState extends State<AgendaPage> with AppelsEspace {
  @override
  late final AuthService auth = widget.auth ?? session;

  List<Map<String, dynamic>> _rdvs = [];
  final Map<String, String> _patients = {};
  final Map<String, String> _telephones = {};

  /// Secrétaire : un 403 veut dire que le cabinet ne lui est pas rattaché (comme le site), au
  /// chargement comme sur une action ; médecin : « Cette page est réservée aux médecins. ».
  @override
  String libelleErreur(ApiException e) =>
      widget.cabinet.parSecretaire && e.interdit ? messageCabinetNonRattache : e.message;

  @override
  String libelleChargement(ApiException e) =>
      widget.cabinet.parSecretaire ? libelleErreur(e) : messageChargement(e, PublicPage.medecins);

  @override
  void initState() {
    super.initState();
    if (auth.estConnecte) recharger();
  }

  @override
  Future<void> recharger() async {
    final rdvs = await chargerAvec((j) => widget.cabinet.agenda(widget.api, j));
    if (rdvs == null || !mounted) return;
    await _chargerPatients();
    if (mounted) setState(() => _rdvs = rdvs);
  }

  /// Noms des patients du cabinet ; un echec laisse « Patient » et l'identifiant abrege.
  Future<void> _chargerPatients() async {
    final jeton = auth.accessToken;
    if (jeton == null) return;
    try {
      for (final p in await widget.cabinet.patients(widget.api, jeton)) {
        final Object? nom = p['nomComplet'];
        if (nom is String && nom.isNotEmpty) _patients[identifiant(p['patientId'])] = nom;
        final tel = telephonePatientRdv(null, p['telephone']);
        if (tel.isNotEmpty) _telephones[identifiant(p['patientId'])] = tel;
      }
    } on Exception {
      // Noms indisponibles.
    }
  }

  String _patient(Map<String, dynamic> rdv) {
    final saisi = rdv['nomPatient'];
    if (saisi is String && saisi.trim().isNotEmpty) return saisi.trim();
    final id = identifiant(rdv['patientId']);
    return _patients[id] ?? libellePatientParDefaut(id);
  }

  /// Numéro à appeler (comme le site) : celui du rendez-vous, sinon celui de la fiche patient.
  String _telephone(Map<String, dynamic> rdv) =>
      telephonePatientRdv(rdv['telephonePatient'], _telephones[identifiant(rdv['patientId'])]);

  /// Déplacer : choix d'un autre créneau libre du cabinet, confirmation, puis POST .../deplacer.
  /// Si le créneau vient d'être pris (409), rien ne change et on le dit.
  Future<void> _deplacer(Map<String, dynamic> rdv) async {
    final id = identifiant(rdv['id']);
    final maintenant = (widget.maintenant ?? DateTime.now)();
    final creneaux = await appeler((j) => widget.cabinet.creneaux(widget.api, j));
    if (creneaux == null || !mounted) return;
    final libres = creneauxPourDeplacer(creneaux, rdv, maintenant);
    final choisi = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(t('Choisissez un nouveau créneau', 'اختر موعدًا جديدًا')),
        children: libres.isEmpty
            ? [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                  child: Text(t('Aucun autre créneau disponible pour le moment.',
                      'لا توجد مواعيد أخرى متاحة حاليًا.')),
                ),
              ]
            : [
                for (final c in libres)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, c),
                    child: Text(formaterDateIso('${c['debut']}')),
                  ),
              ],
      ),
    );
    if (choisi == null || !mounted) return;
    final nouvelleDate = formaterDateIso('${choisi['debut']}');
    // Rendez-vous pris par téléphone : le patient n'a pas de compte, personne ne le prévient.
    final telephone = '${rdv['source']}'.trim().toUpperCase() == 'TELEPHONE';
    final ok = await confirmer(
      t('Déplacer ce rendez-vous ?', 'نقل هذا الموعد؟'),
      '${_patient(rdv)}\n${formaterDateIso('${rdv['debut']}')} → $nouvelleDate\n'
      '${telephone ? t('Pensez à prévenir le patient par téléphone.', 'يرجى إبلاغ المريض هاتفيًا.') : t('Le patient sera prévenu.', 'سيتم إعلام المريض.')}',
      t('Oui, déplacer', 'نعم، انقل'),
    );
    if (!ok) return;
    final fait = await appeler<bool>((j) async {
      try {
        await widget.cabinet.deplacer(widget.api, id, identifiant(choisi['id']), j);
        return true;
      } on ApiException catch (e) {
        if (!e.conflit) rethrow;
        message(t("Ce créneau vient d'être pris. Le rendez-vous n'a pas changé : choisissez un autre créneau.",
            'هذا الموعد حُجز للتوّ. لم يتغيّر الموعد: اختر موعدًا آخر.'));
        return false;
      }
    });
    if (fait == true) {
      message(messageRendezVousDeplaceCabinet(choisi['debut'], patientPrevenu: !telephone));
    }
    if (fait != null) await recharger();
  }

  /// « Rédiger une ordonnance » : formulaire avec le patient et le rendez-vous déjà choisis.
  Future<void> _ordonnance(Map<String, dynamic> rdv) => Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
          builder: (_) => NouvelleOrdonnancePage(
              api: widget.api,
              auth: widget.auth,
              patientId: identifiant(rdv['patientId']),
              rendezVousId: identifiant(rdv['id']))));

  Future<void> _agir(Map<String, dynamic> rdv, ActionRdv action) async {
    if (action == ActionRdv.deplacer) return _deplacer(rdv);
    if (action == ActionRdv.ordonnance) return _ordonnance(rdv);
    final id = identifiant(rdv['id']);
    if (action == ActionRdv.annuler) {
      // Rendez-vous pris par téléphone : le patient n'a pas de compte et l'API ne lui envoie
      // aucun message ; comme sur le site, on ne prétend donc pas qu'il sera prévenu.
      final telephone = '${rdv['source']}'.trim().toUpperCase() == 'TELEPHONE';
      final date = formaterDateIso('${rdv['debut']}');
      final ok = await confirmer(
        t('Annuler ce rendez-vous ?', 'إلغاء هذا الموعد؟'),
        telephone
            ? t('${_patient(rdv)}\n$date\nPensez à prévenir le patient par téléphone.',
                '${_patient(rdv)}\n$date\nيرجى إبلاغ المريض هاتفيًا.')
            : t('${_patient(rdv)}\n$date\nLe patient sera prévenu.',
                '${_patient(rdv)}\n$date\nسيتم إعلام المريض.'),
        t('Oui, annuler', 'نعم، إلغاء'),
      );
      if (!ok) return;
    }
    if (action == ActionRdv.absent) {
      // Irréversible : confirmation, comme sur le site.
      final ok = await confirmer(
        t('Signaler le patient absent à ce rendez-vous ?', 'تسجيل غياب المريض عن هذا الموعد؟'),
        '${_patient(rdv)}\n${formaterDateIso('${rdv['debut']}')}',
        t('Oui', 'نعم'),
      );
      if (!ok) return;
    }
    final c = widget.cabinet;
    final fait = await appeler<bool>((j) async {
      try {
        switch (action) {
          case ActionRdv.honorer:
            await c.honorer(widget.api, id, j);
          case ActionRdv.absent:
            await c.absent(widget.api, id, j);
          case ActionRdv.annuler:
            await c.annuler(widget.api, id, j);
          case ActionRdv.deplacer:
          case ActionRdv.ordonnance:
            break; // traités plus haut
        }
        return true;
      } on ApiException catch (e) {
        // Comme le site : 409 (le rendez-vous n'est plus confirmé, ou pas encore honorable) =
        // motif affiché et agenda rechargé, pour ne plus proposer une action devenue impossible.
        if (!e.conflit) rethrow;
        message(e.message);
        return false;
      }
    });
    if (fait == null) return;
    if (!fait) return recharger();
    final date = formaterDateIso('${rdv['debut']}');
    message(switch (action) {
      ActionRdv.honorer => t('Rendez-vous du $date marqué honoré.', 'تم تسجيل حضور المريض للموعد في $date.'),
      ActionRdv.absent => t('Patient signalé absent au rendez-vous du $date.', 'تم تسجيل غياب المريض عن الموعد في $date.'),
      ActionRdv.annuler => messageRendezVousAnnuleCabinet(rdv['debut'],
          patientPrevenu: '${rdv['source']}'.trim().toUpperCase() != 'TELEPHONE'),
      ActionRdv.deplacer || ActionRdv.ordonnance => '',
    });
    await recharger();
  }

  @override
  Widget build(BuildContext context) {
    final nom = widget.cabinet.nomMedecin;
    return Scaffold(
      appBar: AppBar(
        title: Text(nom == null ? t('Agenda', 'المواعيد') : t('Agenda · $nom', 'مواعيد · $nom')),
        actions: actionsActualiser(),
      ),
      body: corps(
          t('Connectez-vous pour consulter l\'agenda.', 'سجّل الدخول لعرض المواعيد.'), _liste),
    );
  }

  Widget _liste() {
    if (_rdvs.isEmpty) {
      // Comme le site : phrase vide + lien « Ouvrir des créneaux ».
      return ListView(children: [
        VueVide(t('Aucun rendez-vous pour le moment.', 'لا توجد مواعيد حاليًا.')),
        Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) =>
                    CreneauxPage(cabinet: widget.cabinet, api: widget.api, auth: auth))),
            child: Text(t('Ouvrir des créneaux', 'فتح مواعيد')),
          ),
        ),
      ]);
    }
    final c = classerAgenda(_rdvs, (widget.maintenant ?? DateTime.now)());
    // Entrees : un titre de section (String) ou un rendez-vous.
    final entrees = <Object>[
      if (c.aujourdhui.isNotEmpty) ...[t("Aujourd'hui", 'اليوم'), ...c.aujourdhui],
      if (c.aVenir.isNotEmpty) ...[t('À venir', 'القادمة'), ...c.aVenir],
      // Comme le site : seulement des rendez-vous passés -> « À venir » le dit au lieu de disparaître.
      if (c.aujourdhui.isEmpty && c.aVenir.isEmpty) ...[
        t('À venir', 'القادمة'),
        const _AucunAVenir(),
      ],
      if (c.passes.isNotEmpty) ...[t('Passés', 'السابقة'), ...c.passes],
    ];
    return RefreshIndicator(
      onRefresh: recharger,
      child: ListView.builder(
        itemCount: entrees.length,
        itemBuilder: (_, i) {
          final e = entrees[i];
          if (e is _AucunAVenir) return _aucunAVenir();
          if (e is String) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(e, style: Theme.of(context).textTheme.titleSmall),
            );
          }
          return _ligne(e as Map<String, dynamic>);
        },
      ),
    );
  }

  /// Phrase du site selon le cabinet (médecin ou secrétaire) ; le médecin peut ouvrir des créneaux.
  Widget _aucunAVenir() {
    final secretaire = widget.cabinet.parSecretaire;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(secretaire
            ? t('Aucun rendez-vous à venir dans cet agenda.', 'لا توجد مواعيد قادمة في هذا الجدول.')
            : t('Aucun rendez-vous à venir.', 'لا توجد مواعيد قادمة.')),
        if (!secretaire)
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) =>
                    CreneauxPage(cabinet: widget.cabinet, api: widget.api, auth: auth))),
            child: Text(t('Ouvrir des créneaux', 'فتح مواعيد')),
          ),
      ]),
    );
  }

  /// Réservé au médecin (la secrétaire n'écrit pas d'ordonnance), comme sur le site.
  bool _ordonnancePossible(Map<String, dynamic> rdv) =>
      !widget.cabinet.parSecretaire &&
      peutRedigerOrdonnance(rdv['statut'], rdv['source']) &&
      identifiant(rdv['patientId']).isNotEmpty;

  Widget _ligne(Map<String, dynamic> rdv) {
    final grise = estAnnule(rdv['statut']) ? Theme.of(context).disabledColor : null;
    final tel = _telephone(rdv);
    final noteAuto = noteHonoreAuto(rdv['statut'], rdv['debut'], (widget.maintenant ?? DateTime.now)());
    return ListTile(
      leading: Icon(Icons.event, color: grise),
      title: Text(formaterDateIso('${rdv['debut']}'), style: TextStyle(color: grise)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${_patient(rdv)} · ${libelleStatut(statutAgenda(rdv['statut']))}',
            style: TextStyle(color: grise)),
        if (noteAuto.isNotEmpty) Text(noteAuto, style: Theme.of(context).textTheme.bodySmall),
        if (tel.isNotEmpty)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.phone, size: 14, color: grise),
            const SizedBox(width: 4),
            Text(tel, textDirection: TextDirection.ltr, style: TextStyle(color: grise)),
          ]),
      ]),
      onTap: tel.isEmpty
          ? null
          : () => launchUrl(lienTelephone(tel)),
      trailing: actionsCabinetPossibles(rdv['statut']) || _ordonnancePossible(rdv)
          ? PopupMenuButton<ActionRdv>(
              tooltip: t('Actions', 'إجراءات'),
              onSelected: (a) => _agir(rdv, a),
              itemBuilder: (_) => [
                if (actionsCabinetPossibles(rdv['statut'])) ...[
                  // Seulement une fois l'heure du rendez-vous atteinte (comme le site).
                  if (rdvCommence(rdv['debut'], (widget.maintenant ?? DateTime.now)())) ...[
                    PopupMenuItem(value: ActionRdv.honorer, child: Text(t('Marquer honoré', 'تسجيل الحضور'))),
                    PopupMenuItem(value: ActionRdv.absent, child: Text(t('Patient absent', 'المريض غائب'))),
                  ],
                  if (peutDeplacerCabinet(rdv['statut'], rdv['debut'], (widget.maintenant ?? DateTime.now)()))
                    PopupMenuItem(value: ActionRdv.deplacer, child: Text(t('Déplacer', 'نقل'))),
                  PopupMenuItem(value: ActionRdv.annuler, child: Text(t('Annuler', 'إلغاء'))),
                ],
                if (_ordonnancePossible(rdv))
                  PopupMenuItem(
                      value: ActionRdv.ordonnance,
                      child: Text(t('Rédiger une ordonnance', 'كتابة وصفة'))),
              ],
            )
          : null,
    );
  }
}

/// Marqueur de la ligne « Aucun rendez-vous à venir » dans la liste de l'agenda.
class _AucunAVenir {
  const _AucunAVenir();
}
