import 'package:flutter/material.dart';

import '../i18n/langue.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/session.dart';
import '../utils/espace_pro.dart';
import '../utils/identifiants.dart';
import '../utils/libelles.dart';
import '../utils/ordonnances.dart';
import '../widgets/vue_connexion.dart';
import '../widgets/vue_erreur.dart';
import 'detail_ordonnance_page.dart';

/// Ordonnances du patient connecte : date d'emission, code et statut ; le detail au toucher.
class MesOrdonnancesPage extends StatefulWidget {
  const MesOrdonnancesPage({super.key, this.api = const ApiService(), this.auth});

  final ApiService api;

  /// Session a utiliser ; par defaut la session partagee [session].
  final AuthService? auth;

  @override
  State<MesOrdonnancesPage> createState() => _MesOrdonnancesPageState();
}

class _MesOrdonnancesPageState extends State<MesOrdonnancesPage> {
  late final AuthService _auth = widget.auth ?? session;
  List<Map<String, dynamic>> _ordonnances = [];
  bool _charge = false;
  String? _erreur;

  /// Nom complet des praticiens par identifiant (comme la liste du site) ; absent tant que la fiche
  /// n'est pas lue, et un echec n'affiche rien de plus (pas d'identifiant brut).
  final Map<String, String> _noms = {};

  @override
  void initState() {
    super.initState();
    if (_auth.estConnecte) _charger();
  }

  Future<void> _seConnecter() async {
    final ok = await _auth.seConnecter();
    if (!mounted) return;
    if (ok) {
      await _charger();
    } else {
      _message(t('Connexion annulée', 'تم إلغاء تسجيل الدخول'));
    }
  }

  Future<void> _charger() async {
    final token = _auth.accessToken;
    if (token == null) return;
    setState(() {
      _charge = true;
      _erreur = null;
    });
    try {
      final ordonnances = await widget.api.mesOrdonnances(token);
      if (!mounted) return;
      setState(() => _ordonnances = trierParEmission(ordonnances));
      _chargerNoms(_ordonnances);
    } on ApiException catch (e) {
      if (!mounted) return;
      // Jeton expire : retour au bouton « Se connecter ».
      if (e.nonAutorise) _auth.seDeconnecter();
      setState(() => _erreur = messageChargement(e, PublicPage.patients));
    } on Exception catch (e) {
      if (mounted) setState(() => _erreur = messageErreur(e));
    } finally {
      if (mounted) setState(() => _charge = false);
    }
  }

  /// Lit les fiches publiques des praticiens de la liste, une fois par identifiant.
  Future<void> _chargerNoms(List<Map<String, dynamic>> ordonnances) async {
    final ids = {for (final o in ordonnances) identifiant(o['medecinId'])}
      ..removeWhere((id) => id.isEmpty || _noms.containsKey(id));
    for (final id in ids) {
      try {
        final nom = nomPraticien(await widget.api.medecin(id));
        if (!mounted) return;
        if (nom != null) setState(() => _noms[id] = nom);
      } on Exception {
        // Fiche indisponible : la ligne reste sans nom, comme sur le site.
      }
    }
  }

  /// Ouvre le detail de l'ordonnance (identifiant UUID en texte) ; rien sans identifiant.
  Future<void> _ouvrirDetail(Map<String, dynamic> ordonnance) async {
    final id = identifiant(ordonnance['id']);
    if (id.isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailOrdonnancePage(ordonnanceId: id, api: widget.api, auth: _auth),
      ),
    );
    if (mounted) setState(() {}); // la session a pu expirer sur le detail
  }

  void _message(String texte) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texte)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(t('Mes ordonnances', 'وصفاتي الطبية')),
        actions: [
          if (_auth.estConnecte)
            IconButton(
              tooltip: t('Actualiser', 'تحديث'),
              onPressed: _charge ? null : _charger,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: _corps(),
    );
  }

  Widget _corps() {
    if (!_auth.estConnecte) {
      return VueConnexion(
        message: _erreur ??
            t('Connectez-vous pour consulter vos ordonnances.',
                'سجّل الدخول للاطلاع على وصفاتك الطبية.'),
        onSeConnecter: _seConnecter,
      );
    }
    if (_charge) return const Center(child: CircularProgressIndicator());
    final erreur = _erreur;
    if (erreur != null) return VueErreur(message: erreur, onReessayer: _charger);
    if (_ordonnances.isEmpty) {
      return Center(child: Text(t('Aucune ordonnance pour le moment.', 'لا توجد وصفات طبية حاليًا.')));
    }
    return ListView.separated(
      itemCount: _ordonnances.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final o = _ordonnances[i];
        return ListTile(
          leading: const Icon(Icons.description_outlined),
          title: Text('${t('Émise le', 'صدرت في')} ${dateEmission(o)}'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_noms[identifiant(o['medecinId'])] != null)
                Text(_noms[identifiant(o['medecinId'])]!),
              Text('${t('Code', 'الرمز')} ${texteOuTiret(o['codeVerification'])} · ${libelleStatut(o['statut'])}'
                  '${infoStatutOrdonnance(o) == null ? '' : '\n${infoStatutOrdonnance(o)}'}'),
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _ouvrirDetail(o),
        );
      },
    );
  }
}
