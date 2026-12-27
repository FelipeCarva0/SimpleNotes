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

  void _select(int index) {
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
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    // Horizontal: a navegação vira trilho lateral e devolve a
    // altura que a barra inferior ocupava para o conteúdo.
    final isLandscape = size.width > size.height && size.width >= 560;
    final tabs = IndexedStack(
      index: _index,
      children: [_tab(0), _tab(1), _tab(2)],
    );
    if (isLandscape) {
      // Com o teclado aberto a altura visível pode cair abaixo do
      // que os 3 destinos com rótulo ocupam (~192): o trilho
      // achata (sem rótulos) em vez de estourar.
      final visibleHeight =
          size.height - MediaQuery.viewInsetsOf(context).bottom;
      // O limiar acompanha a fonte: com rótulos maiores os
      // destinos ocupam mais altura antes de achatar.
      final compactRail =
          visibleHeight < 260 + 40 * (fontScale - 1).clamp(0.0, 1.5);
      return Scaffold(
        body: Row(
          children: [
            // Rolável: com o teclado aberto a altura encolhe e o
            // trilho não pode estourar por baixo.
            SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: IntrinsicHeight(
                  child: NavigationRail(
                    selectedIndex: _index,
                    onDestinationSelected: _select,
                    // Largura cresce um pouco com a fonte para o
                    // rótulo ("Calendário") não quebrar no meio da
                    // palavra; em 100% continua 80.
                    minWidth: compactRail
                        ? 64
                        : 80 + 16 * (fontScale - 1).clamp(0.0, 1.0),
                    labelType: compactRail
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    destinations: [
                      NavigationRailDestination(
                        icon: Icon(Icons.calendar_month_outlined),
                        selectedIcon: Icon(Icons.calendar_month),
                        label: Text(tr('Calendário')),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.chat_bubble_outline),
                        selectedIcon: Icon(Icons.chat_bubble),
                        label: Text(tr('Notas')),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.person_outline),
                        selectedIcon: Icon(Icons.person),
                        label: Text(tr('Eu')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: tabs),
          ],
        ),
      );
    }
    return Scaffold(
      body: tabs,
      bottomNavigationBar: NavigationBar(
        // Altura padrão (80) até a fonte máxima do app (1,5);
        // acima disso cresce para o rótulo não estourar a barra.
        height: fontScale <= 1.5 ? null : 80 + 20 * (fontScale - 1.5),
        selectedIndex: _index,
        onDestinationSelected: _select,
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
