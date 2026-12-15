import 'package:flutter/material.dart';
import 'calendar_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';
import '../l10n/translations.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 1;

  // Abas construídas só na primeira visita: o IndexedStack mantém o
  // estado de quem já foi construída, mas construir Calendário e Eu já
  // na abertura (consulta de marcações, TableCalendar, configurações)
  // era trabalho jogado fora, pois o app abre na aba Notas.
  final Set<int> _visited = {1};

  Widget _tab(int index) {
    if (!_visited.contains(index)) return const SizedBox.shrink();
    return switch (index) {
      0 => const CalendarScreen(isTab: true),
      2 => const SettingsScreen(),
      _ => const HomeScreen(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [_tab(0), _tab(1), _tab(2)],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) {
          // Trocar de aba é trocar de tela, mas não é navegação:
          // sem isto o aviso de uma aba vazava pras outras. O
          // observador de rotas (top_notices.dart) cuida das
          // telas empilhadas; aqui é a aba.
          if (index != _index) {
            ScaffoldMessenger.of(context).clearSnackBars();
          }
          setState(() {
            _index = index;
            _visited.add(index);
          });
        },
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: tr('Calendário'),
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat_bubble),
            label: tr('Notas'),
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: tr('Eu'),
          ),
        ],
      ),
    );
  }
}
