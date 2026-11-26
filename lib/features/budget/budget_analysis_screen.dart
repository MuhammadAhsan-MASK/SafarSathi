import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../core/theme.dart';
import '../../core/currency_provider.dart';
import '../../core/url_helper.dart';
import 'itinerary_screen.dart';
import 'split_bill_screen.dart';
import 'services/budget_matcher_service.dart';
import '../hotels/models/hotel_model.dart';
import '../restaurants/models/restaurant_model.dart';
import '../transport/models/transport_model.dart';
import '../attractions/models/attraction_model.dart';
import '../hotels/hotel_detail_screen.dart';
import '../restaurants/restaurant_detail_screen.dart';
import '../transport/transport_detail_screen.dart';

class BudgetAnalysisScreen extends StatefulWidget {
  final String origin;
  final String destination;
  final double budget;
  final DateTime startDate;
  final DateTime endDate;
  final int travelers;
  final int? rooms;
  final String? preferredTransportMode;
  final String? outboundTransportMode;
  final String? returnTransportMode;

  const BudgetAnalysisScreen({
    super.key,
    this.origin = 'Karachi',
    required this.destination,
    required this.budget,
    required this.startDate,
    required this.endDate,
    required this.travelers,
    this.rooms,
    this.preferredTransportMode = 'any',
    this.outboundTransportMode,
    this.returnTransportMode,
  });

  @override
  State<BudgetAnalysisScreen> createState() => _BudgetAnalysisScreenState();
}

class _BudgetAnalysisScreenState extends State<BudgetAnalysisScreen> {
  final BudgetMatcherService _matcherService = BudgetMatcherService();

  late double _budget;
  late Future<List<TransportOption>> _outboundTransportFuture;
  late Future<List<TransportOption>> _returnTransportFuture;
  late Future<List<Hotel>> _hotelFuture;
  late Future<List<Restaurant>> _restaurantFuture;
  late Future<List<Attraction>> _attractionFuture;

  late double _maxNightlyHotelBudget;
  late double _maxMealBudget;
  late double _maxOutboundTransportBudget;
  late double _maxReturnTransportBudget;
  late double _maxActivityBudget;
  late int _dayCount;
  late int _nightsCount;
  late int _roomsNeeded;

  // Smart selectable & customizable Transport (Both Ways) & Stay tracking
  TransportOption? _selectedGoingTransport;
  TransportOption? _selectedReturnTransport;
  Hotel? _selectedHotel;
  double? _customTransportCost;
  double? _customStayCost;
  bool _isRoundTripTransport = true;

  bool _outboundLoaded = false;
  bool _returnLoaded = false;
  double? _minGoingFare;
  double? _minReturnFare;
  bool _hasAffordableOutbound = true;
  bool _hasAffordableReturn = true;
  bool _hotelsLoaded = false;
  bool _hasAffordableHotels = true;

  String get _effectiveOutboundMode =>
      (widget.outboundTransportMode ?? widget.preferredTransportMode ?? 'any').trim().toLowerCase();

  String get _effectiveReturnMode =>
      (widget.returnTransportMode ?? widget.preferredTransportMode ?? 'any').trim().toLowerCase();

  // Backward compatibility getters
  bool get _transportLoaded => _outboundLoaded && (!_isRoundTripTransport || _returnLoaded);
  bool get _hasAffordableTransport => _hasAffordableOutbound && (!_isRoundTripTransport || _hasAffordableReturn);
  double? get _minRouteTransportFare => (_minGoingFare != null && _minReturnFare != null)
      ? ((_minGoingFare! + _minReturnFare!) / 2)
      : _minGoingFare;

  double _getModeMarketBaseline(String mode) {
    switch (mode) {
      case 'flight':
        return 22000.0;
      case 'train':
        return 4500.0;
      case 'bus':
        return 4500.0;
      default:
        return 4500.0;
    }
  }

  double _getModeCeiling(String mode) {
    switch (mode) {
      case 'flight':
        return 32000.0; // Realistic domestic flight max in Pakistan (PIA, Serene, Airblue)
      case 'train':
        return 12000.0; // AC Sleeper / Green Line max
      case 'bus':
        return 9500.0;  // Daewoo Sleeper / Faisal Movers Business max
      default:
        return 10000.0;
    }
  }

  void _calculateCaps() {
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final outBase = _getModeMarketBaseline(_effectiveOutboundMode);
    final outCeil = _getModeCeiling(_effectiveOutboundMode);
    final retBase = _isRoundTripTransport ? _getModeMarketBaseline(_effectiveReturnMode) : 0.0;
    final retCeil = _isRoundTripTransport ? _getModeCeiling(_effectiveReturnMode) : 0.0;

    if (_customTransportCost != null) {
      if (_customTransportCost == 0) {
        _maxOutboundTransportBudget = 0.0;
        _maxReturnTransportBudget = 0.0;
      } else {
        final totalBase = outBase + retBase;
        if (_isRoundTripTransport && totalBase > 0) {
          final outRatio = outBase / totalBase;
          final retRatio = retBase / totalBase;
          _maxOutboundTransportBudget = ((_customTransportCost! * outRatio) / groupSize).clamp(1000.0, 50000.0);
          _maxReturnTransportBudget = ((_customTransportCost! * retRatio) / groupSize).clamp(1000.0, 50000.0);
        } else {
          _maxOutboundTransportBudget = (_customTransportCost! / groupSize).clamp(1000.0, 50000.0);
          _maxReturnTransportBudget = 0.0;
        }
      }
    } else {
      // Smart Realistic Transport Allocation:
      // A bus ticket never costs 27K, and domestic flights top out around 30K-32K.
      // Therefore, transport caps scale realistically between market baseline and ceiling,
      // without consuming an arbitrary 65% of large/luxury trip budgets.
      final totalBaseForGroup = (outBase + retBase) * groupSize;
      final totalCeilForGroup = (outCeil + retCeil) * groupSize;

      if (_budget >= totalCeilForGroup * 1.5) {
        // High/Luxury budget: cap transport at the realistic market ceiling!
        _maxOutboundTransportBudget = outCeil;
        _maxReturnTransportBudget = _isRoundTripTransport ? retCeil : 0.0;
      } else if (_budget <= totalBaseForGroup) {
        // Very tight budget: cap transport near baseline proportionally
        final availPerPerson = (_budget * 0.70) / groupSize;
        if (_isRoundTripTransport && (outBase + retBase) > 0) {
          _maxOutboundTransportBudget = (availPerPerson * (outBase / (outBase + retBase))).clamp(1000.0, outCeil);
          _maxReturnTransportBudget = (availPerPerson * (retBase / (outBase + retBase))).clamp(1000.0, retCeil);
        } else {
          _maxOutboundTransportBudget = availPerPerson.clamp(1000.0, outCeil);
          _maxReturnTransportBudget = 0.0;
        }
      } else {
        // Mid-range budget: smoothly interpolate between baseline and ceiling
        final factor = ((_budget - totalBaseForGroup) / (totalCeilForGroup * 1.5 - totalBaseForGroup)).clamp(0.0, 1.0);
        _maxOutboundTransportBudget = (outBase + (outCeil - outBase) * factor).clamp(outBase, outCeil);
        _maxReturnTransportBudget = _isRoundTripTransport
            ? (retBase + (retCeil - retBase) * factor).clamp(retBase, retCeil)
            : 0.0;
      }
    }

    final totalAllocatedTransport = (_customTransportCost != null)
        ? _customTransportCost!.clamp(0.0, _budget)
        : (_maxOutboundTransportBudget + _maxReturnTransportBudget) * groupSize;

    final remainingForStayFood = (_budget - totalAllocatedTransport).clamp(0.0, _budget);

    // Hotel allocation:
    // When remaining budget is generous, allow hotel cap to comfortably match 4-star and 5-star luxury suites
    // (e.g. Serena, Marriott, PC @ 35k - 60k/night) rather than clamping down to budget stays.
    final double rawNightlyHotel;
    if (_customStayCost != null) {
      rawNightlyHotel = (_nightsCount > 0 && _roomsNeeded > 0)
          ? (_customStayCost! / (_nightsCount * _roomsNeeded))
          : 0.0;
    } else if (_nightsCount > 0) {
      final double stayShare = (_budget >= 300000) ? 0.70 : (_nightsCount >= 5 ? 0.60 : 0.55);
      final allocatedStayPool = remainingForStayFood * stayShare;
      rawNightlyHotel = allocatedStayPool / (_nightsCount * _roomsNeeded);
    } else {
      rawNightlyHotel = 0.0;
    }

    final totalAllocatedStay = (_customStayCost != null)
        ? _customStayCost!.clamp(0.0, _budget)
        : (rawNightlyHotel * _nightsCount * _roomsNeeded);

    final remainingForFoodActivities = (_budget - totalAllocatedTransport - totalAllocatedStay).clamp(0.0, _budget);

    // Dining & Activities:
    // Scale meal budget realistically: fine dining restaurants (Monal, Tuscany, Sumo) cost 2,500 - 4,500/meal.
    final rawMeal = (remainingForFoodActivities * 0.65) / (_dayCount * 3 * groupSize);
    final rawActivity = (remainingForFoodActivities * 0.35) / (_dayCount * groupSize);

    _maxNightlyHotelBudget = (_customStayCost != null && _customStayCost == 0)
        ? 0.0
        : rawNightlyHotel.clamp(500.0, 80000.0);
    _maxMealBudget = rawMeal.clamp(150.0, 15000.0);
    _maxActivityBudget = rawActivity.clamp(100.0, 25000.0);
  }

  void _loadAllMatchedOptions({bool preserveUserPicks = true}) {
    _calculateCaps();
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;

    // 1. Outbound (Going) Transport
    if (_customTransportCost != null && _customTransportCost == 0) {
      _outboundLoaded = true;
      _hasAffordableOutbound = true;
      _selectedGoingTransport = null;
      _outboundTransportFuture = Future.value(<TransportOption>[]);
    } else {
      _outboundTransportFuture = _matcherService
          .getAffordableTransport(
            origin: widget.origin,
            destination: widget.destination,
            maxFare: _maxOutboundTransportBudget,
            transportMode: _effectiveOutboundMode,
          )
          .then((options) {
        if (mounted) {
          final affordable = options.where((o) => o.fare <= _maxOutboundTransportBudget).toList();
          double? cheapest;
          if (options.isNotEmpty) {
            cheapest = options.map((o) => o.fare).reduce((a, b) => a < b ? a : b);
          }
          final pool = affordable.isNotEmpty ? affordable : options;
          TransportOption? autoPick;
          final bool needsPick = !preserveUserPicks ||
              _selectedGoingTransport == null ||
              (_selectedGoingTransport != null && _selectedGoingTransport!.fare > _maxOutboundTransportBudget);
          if (needsPick && pool.isNotEmpty) {
            final pickIdx = (pool.length > 2 && _maxOutboundTransportBudget > 15000)
                ? (pool.length ~/ 2)
                : 0;
            autoPick = pool[pickIdx];
          }
          setState(() {
            _outboundLoaded = true;
            _minGoingFare = cheapest;
            _hasAffordableOutbound = affordable.isNotEmpty ||
                (autoPick != null && (autoPick.fare * groupSize) <= (_budget * 0.75));
            if (autoPick != null) _selectedGoingTransport = autoPick;
          });
        }
        return options;
      });
    }

    // 2. Return Transport (Coming Back)
    if (_isRoundTripTransport) {
      if (_customTransportCost != null && _customTransportCost == 0) {
        _returnLoaded = true;
        _hasAffordableReturn = true;
        _selectedReturnTransport = null;
        _returnTransportFuture = Future.value(<TransportOption>[]);
      } else {
        _returnTransportFuture = _matcherService
            .getAffordableTransport(
              origin: widget.destination,
              destination: widget.origin,
              maxFare: _maxReturnTransportBudget,
              transportMode: _effectiveReturnMode,
            )
            .then((options) {
          if (mounted) {
            final affordable = options.where((o) => o.fare <= _maxReturnTransportBudget).toList();
            double? cheapest;
            if (options.isNotEmpty) {
              cheapest = options.map((o) => o.fare).reduce((a, b) => a < b ? a : b);
            }
            final pool = affordable.isNotEmpty ? affordable : options;
            TransportOption? autoPick;
            final bool needsPick = !preserveUserPicks ||
                _selectedReturnTransport == null ||
                (_selectedReturnTransport != null && _selectedReturnTransport!.fare > _maxReturnTransportBudget);
            if (needsPick && pool.isNotEmpty) {
              final pickIdx = (pool.length > 2 && _maxReturnTransportBudget > 15000)
                  ? (pool.length ~/ 2)
                  : 0;
              autoPick = pool[pickIdx];
            }
            setState(() {
              _returnLoaded = true;
              _minReturnFare = cheapest;
              _hasAffordableReturn = affordable.isNotEmpty ||
                  (autoPick != null && (autoPick.fare * groupSize) <= (_budget * 0.75));
              if (autoPick != null) _selectedReturnTransport = autoPick;
            });
          }
          return options;
        });
      }
    } else {
      _returnLoaded = true;
      _hasAffordableReturn = true;
      _selectedReturnTransport = null;
      _returnTransportFuture = Future.value(<TransportOption>[]);
    }

    // 3. Hotels
    if (_nightsCount == 0 || (_customStayCost != null && _customStayCost == 0)) {
      _hotelsLoaded = true;
      _hasAffordableHotels = true;
      _selectedHotel = null;
      _hotelFuture = Future.value(<Hotel>[]);
    } else {
      _hotelFuture = _matcherService
          .getAffordableHotels(widget.destination, _maxNightlyHotelBudget)
          .then((hotels) {
        if (mounted) {
          Hotel? autoPick;
          final bool needsPick = !preserveUserPicks ||
              _selectedHotel == null ||
              (_selectedHotel != null && _lowestHotelPrice(_selectedHotel!) > _maxNightlyHotelBudget);
          if (needsPick && hotels.isNotEmpty) {
            autoPick = hotels.first;
          }
          setState(() {
            _hotelsLoaded = true;
            _hasAffordableHotels = hotels.isNotEmpty;
            if (autoPick != null) _selectedHotel = autoPick;
          });
        }
        return hotels;
      });
    }

    // 4. Dining & Attractions
    _restaurantFuture = _matcherService.getAffordableRestaurants(widget.destination, _maxMealBudget);
    _attractionFuture = _matcherService.getAffordableAttractions(widget.destination, _maxActivityBudget);
  }

  void _applyRecommendedBudget(double newBudget) {
    setState(() {
      _budget = newBudget;
      _customTransportCost = null;
      _customStayCost = null;
      _loadAllMatchedOptions(preserveUserPicks: false);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Budget updated to PKR ${newBudget.toStringAsFixed(0)}! Options refreshed.'),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _budget = widget.budget;
    final days = widget.endDate.isBefore(widget.startDate)
        ? 1
        : widget.endDate.difference(widget.startDate).inDays + 1;
    _dayCount = days > 0 ? days : 1;
    _nightsCount = _dayCount > 1 ? _dayCount - 1 : 0;
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final minRooms = (groupSize / 5.0).ceil();
    final maxRooms = groupSize;
    if (widget.rooms != null) {
      _roomsNeeded = widget.rooms!.clamp(minRooms, maxRooms);
    } else {
      _roomsNeeded = ((groupSize / 2.0).ceil()).clamp(minRooms, maxRooms);
    }

    _loadAllMatchedOptions();
  }

  double _lowestHotelPrice(Hotel h) {
    final positivePrices = h.typePrices.values.where((v) => v > 0).toList();
    if (positivePrices.isNotEmpty) {
      return positivePrices.reduce((a, b) => a < b ? a : b);
    }
    return h.price > 0 ? h.price : 3500.0;
  }

  String _formatModeName(String mode) {
    switch (mode) {
      case 'bus':
        return 'Bus & Coach';
      case 'train':
        return 'Train & Rail';
      case 'flight':
        return 'Flight';
      default:
        return 'All Modes';
    }
  }

  IconData _formatModeIcon(String mode) {
    switch (mode) {
      case 'train':
        return Icons.train_rounded;
      case 'flight':
        return Icons.flight_rounded;
      case 'bus':
        return Icons.directions_bus_rounded;
      default:
        return Icons.commute_rounded;
    }
  }

  double get _effectiveGoingCost {
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    if (_selectedGoingTransport != null) {
      return _selectedGoingTransport!.fare * groupSize;
    }
    return _maxOutboundTransportBudget * groupSize;
  }

  double get _effectiveReturnCost {
    if (!_isRoundTripTransport) return 0.0;
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    if (_selectedReturnTransport != null) {
      return _selectedReturnTransport!.fare * groupSize;
    }
    return _maxReturnTransportBudget * groupSize;
  }

  double get _effectiveTransportCost {
    if (_customTransportCost != null) return _customTransportCost!;
    return _effectiveGoingCost + _effectiveReturnCost;
  }

  double get _effectiveStayCost {
    if (_customStayCost != null) return _customStayCost!;
    if (_nightsCount == 0) return 0.0;
    if (_selectedHotel != null) {
      return _lowestHotelPrice(_selectedHotel!) * _nightsCount * _roomsNeeded;
    }
    final remaining = (_budget - _effectiveTransportCost).clamp(0.0, _budget);
    return (_maxNightlyHotelBudget * _nightsCount * _roomsNeeded).clamp(0.0, remaining);
  }

  double get _netDailySpendable => (_budget - _effectiveTransportCost - _effectiveStayCost).clamp(0.0, _budget);

  double get _recommendedFoodActivityCost {
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final cappedFood = _maxMealBudget * 3 * _dayCount * groupSize;
    final cappedActivity = _maxActivityBudget * _dayCount * groupSize;
    return (cappedFood + cappedActivity).clamp(0.0, _netDailySpendable);
  }

  double get _surplusReserve => (_netDailySpendable - _recommendedFoodActivityCost).clamp(0.0, _budget);

  double get _recommendedBudget {
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;

    // 1. Minimum Transport needed for both legs
    double outBaseline = _effectiveOutboundMode == 'flight' ? 22000.0 : (_effectiveOutboundMode == 'train' ? 4200.0 : 3500.0);
    double retBaseline = _effectiveReturnMode == 'flight' ? 22000.0 : (_effectiveReturnMode == 'train' ? 4200.0 : 3500.0);

    double minOutFare = _selectedGoingTransport?.fare.toDouble() ?? _minGoingFare ?? outBaseline;
    double minRetFare = _isRoundTripTransport
        ? (_selectedReturnTransport?.fare.toDouble() ?? _minReturnFare ?? retBaseline)
        : 0.0;
    double minTransport = (minOutFare + minRetFare) * groupSize;

    // 2. Minimum Stay needed
    double minStay = 0.0;
    if (_nightsCount > 0) {
      if (_selectedHotel != null) {
        minStay = _lowestHotelPrice(_selectedHotel!) * _nightsCount * _roomsNeeded;
      } else {
        minStay = 2800.0 * _nightsCount * _roomsNeeded;
      }
    }

    // 3. Minimum Daily Subsistence (Food ~ PKR 1,200/day/person)
    final minFood = 1200.0 * _dayCount * groupSize;

    // 4. Basic Sightseeing / Local transit (~ PKR 600/day/person)
    final minActivities = 600.0 * _dayCount * groupSize;

    // 5. Total with 5% safety buffer
    final rawTotal = (minTransport + minStay + minFood + minActivities) * 1.05;
    final rounded = (rawTotal / 500).ceil() * 500.0;
    return rounded > _budget ? rounded : (_budget + 5000.0);
  }

  bool get _isTripImpossible {
    if (_effectiveTransportCost + _effectiveStayCost > _budget) return true;
    if (_transportLoaded && !_hasAffordableTransport && _customTransportCost == null) {
      final groupSize = widget.travelers > 0 ? widget.travelers : 1;
      final legs = _isRoundTripTransport ? 2 : 1;
      if (_minRouteTransportFare == null || (_minRouteTransportFare! * legs * groupSize) > _budget) {
        return true;
      }
      if (_nightsCount > 0 && _hotelsLoaded && !_hasAffordableHotels && _customStayCost == null) {
        return true;
      }
    }
    return false;
  }

  Future<void> _launchUrl(String url) => launchExternalUrl(context, url);

  @override
  Widget build(BuildContext context) {
    final currency = Provider.of<CurrencyProvider>(context);

    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: const Text('Budget Analysis', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: AppTheme.primaryPurple,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _buildHealthScoreCard(),
            ),
            if (_isTripImpossible) ...[
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _buildImpossibleTripBanner(currency),
              ),
            ],
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: _buildCostSummary(currency),
            ),
            const SizedBox(height: 24),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  const Icon(Icons.verified, color: Colors.green, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Options Matched to Your Budget:',
                      style: GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 1. Going Transport (Departure)
            _buildSectionHeader(
              'Going to ${widget.destination} (${_formatModeName(_effectiveOutboundMode)})',
              _customTransportCost != null && _customTransportCost == 0
                  ? 'Own Transport (Free)'
                  : '< ${currency.formatPrice(_maxOutboundTransportBudget)} /person',
              _formatModeIcon(_effectiveOutboundMode),
            ),
            if (_customTransportCost != null && _customTransportCost == 0)
              _buildOwnTransportCard('Own / Pre-Booked Going Journey (${widget.origin} → ${widget.destination})')
            else ...[
              if (_outboundLoaded && !_hasAffordableOutbound)
                _buildNoBudgetTransportBanner(currency, isReturn: false),
              _buildFutureBuilder<List<TransportOption>>(
                _outboundTransportFuture,
                (transports) => _buildTransportList(transports, isReturn: false),
                emptyBuilder: () => _buildNoBudgetTransportBanner(currency, isReturn: false),
              ),
            ],

            const SizedBox(height: 18),

            // 2. Return Transport (Coming Back)
            if (_isRoundTripTransport) ...[
              _buildSectionHeader(
                'Return to ${widget.origin} (${_formatModeName(_effectiveReturnMode)})',
                _customTransportCost != null && _customTransportCost == 0
                    ? 'Own Transport (Free)'
                    : '< ${currency.formatPrice(_maxReturnTransportBudget)} /person',
                _formatModeIcon(_effectiveReturnMode),
              ),
              if (_customTransportCost != null && _customTransportCost == 0)
                _buildOwnTransportCard('Own / Pre-Booked Return Journey (${widget.destination} → ${widget.origin})')
              else ...[
                if (_returnLoaded && !_hasAffordableReturn)
                  _buildNoBudgetTransportBanner(currency, isReturn: true),
                _buildFutureBuilder<List<TransportOption>>(
                  _returnTransportFuture,
                  (transports) => _buildTransportList(transports, isReturn: true),
                  emptyBuilder: () => _buildNoBudgetTransportBanner(currency, isReturn: true),
                ),
              ],
              const SizedBox(height: 18),
            ],

            // 2. Hotels
            if (_nightsCount == 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.wb_sunny_outlined, color: Color(0xFF059669), size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '1-Day Trip Selected — No overnight hotel stay required.',
                          style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF065F46)),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (_customStayCost != null && _customStayCost == 0) ...[
              _buildSectionHeader(
                'Hotels in ${widget.destination}',
                'Family / Own Stay (Free)',
                Icons.hotel,
              ),
              _buildOwnStayCard(),
            ] else ...[
              _buildSectionHeader(
                'Hotels in ${widget.destination}',
                '< ${currency.formatPrice(_maxNightlyHotelBudget)} /night',
                Icons.hotel,
              ),
              _buildFutureBuilder<List<Hotel>>(
                _hotelFuture,
                (hotels) => _buildHotelList(hotels),
                emptyBuilder: () => _buildNoBudgetHotelsCard(currency),
              ),
            ],

            const SizedBox(height: 18),

            // 3. Restaurants
            _buildSectionHeader(
              'Restaurants & Dining',
              '< ${currency.formatPrice(_maxMealBudget)} /meal',
              Icons.restaurant,
            ),
            _buildFutureBuilder<List<Restaurant>>(_restaurantFuture, (restaurants) => _buildRestaurantList(restaurants)),

            const SizedBox(height: 18),

            // 4. Attractions & Activities
            _buildSectionHeader(
              'Attractions & Sightseeing',
              'Entry fees within budget',
              Icons.attractions,
            ),
            _buildFutureBuilder<List<Attraction>>(_attractionFuture, (attractions) => _buildAttractionList(attractions)),

            const SizedBox(height: 32),

            // Action Buttons
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.route_outlined, size: 22),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('View Detailed Route & Daily Budget', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => ItineraryScreen(
                        origin: widget.origin,
                        destination: widget.destination,
                        startDate: widget.startDate,
                        endDate: widget.endDate,
                        budget: _budget,
                        travelers: widget.travelers,
                        transportCost: _effectiveTransportCost,
                        stayCost: _effectiveStayCost,
                      ),
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryPurple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    elevation: 3,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.group_outlined, size: 20),
                  label: const Text('Split Bill / Group Expense Tracker', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const SplitBillScreen()),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primaryOrange,
                    side: const BorderSide(color: AppTheme.primaryOrange, width: 1.5),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, String budgetCap, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTheme.primaryPurple.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 17, color: AppTheme.primaryPurple),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.bold, color: const Color(0xFF1E293B)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                budgetCap,
                style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.bold, color: const Color(0xFF047857)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFutureBuilder<T>(
    Future<T> future,
    Widget Function(T) builder, {
    Widget Function()? emptyBuilder,
  }) {
    return FutureBuilder<T>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          );
        } else if (snapshot.hasError || !snapshot.hasData || (snapshot.data is List && (snapshot.data as List).isEmpty)) {
          if (emptyBuilder != null) {
            return emptyBuilder();
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 20),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.grey, size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "No options within exact cap. Showing best-value alternatives in destination.",
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return builder(snapshot.data as T);
      },
    );
  }

  List<String> _getSuggestedBudgetStayAreas(String destination) {
    final lower = destination.toLowerCase();
    if (lower.contains('hunza')) {
      return ['Aliabad Bazaar', 'Ganish Village', 'Altit Side Streets', 'Gulmit Homestays'];
    } else if (lower.contains('skardu')) {
      return ['Skardu Main Bazaar', 'Hussainabad', 'Satellite Town', 'Old Skardu Road'];
    } else if (lower.contains('murree')) {
      return ['Lower Bazaar', 'Jhika Gali', 'Kashmir Point Side Lanes', 'Sunny Bank'];
    } else if (lower.contains('swat') || lower.contains('kalam')) {
      return ['Mingora Side Streets', 'Fizagat', 'Bahrain Riverbank', 'Utror Homestays'];
    } else if (lower.contains('naran') || lower.contains('kaghan')) {
      return ['Kaghan Town', 'Paras Rest Houses', 'Battakundi', 'Shogran Lower Village'];
    } else if (lower.contains('islamabad') || lower.contains('rawalpindi')) {
      return ['G-9 / G-10 Markaz Rooms', 'Bahria Town Apartments', 'Saddar (Rawalpindi)', 'F-10 Airbnbs'];
    } else if (lower.contains('lahore')) {
      return ['Johar Town Airbnbs', 'Gulberg Side Lanes', 'Model Town', 'Lakshmi Chowk Hostels'];
    } else if (lower.contains('karachi')) {
      return ['Clifton Block 2/8 Airbnbs', 'PECHS Guesthouses', 'Gulshan-e-Iqbal', 'Bahadurabad'];
    } else if (lower.contains('multan')) {
      return ['Bosan Road Guesthouses', 'Gulgasht Colony', 'Cantt Side Streets', 'Nishtar Road'];
    } else if (lower.contains('bahawalpur')) {
      return ['Model Town A/B', 'University Chowk', 'Fareed Gate Side Streets', 'Satellite Town'];
    } else if (lower.contains('peshawar')) {
      return ['University Town', 'Saddar Bazaar Guesthouses', 'Hayatabad Phase 1/2'];
    } else if (lower.contains('quetta')) {
      return ['Jinnah Road', 'Satellite Town', 'Samungli Road Guesthouses'];
    } else if (lower.contains('gwadar')) {
      return ['Airport Road Guesthouses', 'Marine Drive Backlanes', 'Main Bazaar Rooms'];
    } else if (lower.contains('chitral') || lower.contains('neelum') || lower.contains('kumrat') || lower.contains('gilgit')) {
      return ['Main Bazaar Rest Houses', 'Local Village Homestays', 'Riverbank Guesthouses'];
    }
    return ['Main City Bazaar Side Streets', 'Local Homestays & Airbnbs', 'Bus Terminal Guesthouses'];
  }

  Widget _buildNoBudgetHotelsCard(CurrencyProvider currency) {
    final areas = _getSuggestedBudgetStayAreas(widget.destination);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFFDE68A), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.amber.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.home_work_rounded, color: Color(0xFFD97706), size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'No Hotels Available Within Budget',
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                    color: const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'According to your budget (< ${currency.formatPrice(_maxNightlyHotelBudget)}/night), there are no listed hotels available in ${widget.destination}. You can try local Airbnb rooms, homestays, or small budget hotels nearby.',
            style: GoogleFonts.poppins(fontSize: 12, color: const Color(0xFF78350F), height: 1.4),
          ),
          const SizedBox(height: 12),
          Text(
            'SUGGESTED AFFORDABLE AREAS IN ${widget.destination.toUpperCase()}:',
            style: GoogleFonts.poppins(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: const Color(0xFFB45309),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: areas.map((area) {
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.location_on_rounded, size: 12, color: Color(0xFFD97706)),
                    const SizedBox(width: 4),
                    Text(
                      area,
                      style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF78350F)),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    final query = Uri.encodeComponent('${widget.destination}, Pakistan');
                    _launchUrl('https://www.airbnb.com/s/$query/homes');
                  },
                  icon: const Icon(Icons.travel_explore_rounded, size: 16),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Search Local Airbnbs', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFB45309),
                    side: const BorderSide(color: Color(0xFFD97706)),
                    backgroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Adjust Budget', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTransportList(List<TransportOption> options, {bool isReturn = false}) {
    final currency = Provider.of<CurrencyProvider>(context, listen: false);
    final activeSelected = isReturn ? _selectedReturnTransport : _selectedGoingTransport;

    return SizedBox(
      height: 158,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: options.length,
        itemBuilder: (context, index) {
          final t = options[index];
          final currentLegCap = isReturn ? _maxReturnTransportBudget : _maxOutboundTransportBudget;
          final isWithin = t.fare <= currentLegCap;
          final isSelected = activeSelected?.id == t.id && _customTransportCost == null;

          return InkWell(
            onTap: () {
              setState(() {
                if (isReturn) {
                  _selectedReturnTransport = t;
                } else {
                  _selectedGoingTransport = t;
                }
                _customTransportCost = null;
              });
            },
            borderRadius: BorderRadius.circular(14),
            child: Card(
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              elevation: isSelected ? 4 : 1.5,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isSelected ? AppTheme.primaryPurple : Colors.transparent,
                  width: isSelected ? 2 : 0,
                ),
              ),
              child: Container(
                width: 200,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        CircleAvatar(
                          radius: 15,
                          backgroundColor: AppTheme.primaryPurple.withValues(alpha: 0.1),
                          child: Icon(t.icon, color: AppTheme.primaryPurple, size: 17),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.primaryPurple
                                : (isWithin ? Colors.green.shade50 : Colors.orange.shade50),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isSelected ? '✓ Selected' : (isWithin ? 'Within Cap' : 'Alternative'),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                              color: isSelected
                                  ? Colors.white
                                  : (isWithin ? Colors.green.shade800 : Colors.orange.shade800),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      t.type,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      t.route,
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Spacer(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            currency.formatPrice(t.fare),
                            style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 13.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        InkWell(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => TransportDetailScreen(option: t)),
                          ),
                          child: const Text(
                            'Details →',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryPurple),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHotelList(List<Hotel> hotels) {
    final currency = Provider.of<CurrencyProvider>(context, listen: false);
    return SizedBox(
      height: 205,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: hotels.length,
        itemBuilder: (context, index) {
          final h = hotels[index];
          final effectivePrice = _lowestHotelPrice(h);
          final isWithin = effectivePrice <= _maxNightlyHotelBudget;
          final isSelected = _selectedHotel?.id == h.id && _customStayCost == null;

          return GestureDetector(
            onTap: () {
              setState(() {
                _selectedHotel = h;
                _customStayCost = null;
              });
            },
            child: Card(
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              clipBehavior: Clip.antiAlias,
              elevation: isSelected ? 4 : 1.5,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: isSelected ? AppTheme.primaryPurple : Colors.transparent,
                  width: isSelected ? 2 : 0,
                ),
              ),
              child: SizedBox(
                width: 170,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        if (h.imageUrl != null && h.imageUrl!.isNotEmpty)
                          Image.network(
                            h.imageUrl!,
                            height: 105,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(height: 105, color: Colors.grey[200], child: const Icon(Icons.hotel)),
                          )
                        else
                          Container(height: 105, color: Colors.grey[300], child: const Icon(Icons.image)),
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: isSelected ? AppTheme.primaryPurple : (isWithin ? Colors.green : Colors.orange),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isSelected ? '✓ Selected' : (isWithin ? 'Within Cap' : 'Alternative'),
                              style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            h.name,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  '${currency.formatPrice(effectivePrice)}/n',
                                  style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 11.5),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              InkWell(
                                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HotelDetailScreen(hotel: h))),
                                child: const Text(
                                  'View',
                                  style: TextStyle(color: AppTheme.primaryPurple, fontWeight: FontWeight.bold, fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRestaurantList(List<Restaurant> rests) {
    final currency = Provider.of<CurrencyProvider>(context, listen: false);
    return SizedBox(
      height: 195,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: rests.length,
        itemBuilder: (context, index) {
          final r = rests[index];
          final posPrices = r.typePrices.values.where((v) => v > 0).toList();
          final effectivePrice = posPrices.isNotEmpty
              ? posPrices.reduce((a, b) => a < b ? a : b)
              : (r.price > 0 ? r.price : 600.0);
          final isWithin = effectivePrice <= _maxMealBudget;
          return GestureDetector(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RestaurantDetailScreen(restaurant: r))),
            child: Card(
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              clipBehavior: Clip.antiAlias,
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: SizedBox(
                width: 165,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        if (r.imageUrl != null && r.imageUrl!.isNotEmpty)
                          Image.network(
                            r.imageUrl!,
                            height: 105,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(height: 105, color: Colors.grey[200], child: const Icon(Icons.restaurant)),
                          )
                        else
                          Container(height: 105, color: Colors.grey[300], child: const Icon(Icons.restaurant)),
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: isWithin ? Colors.green : Colors.orange,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isWithin ? 'Within Budget' : 'Alternative',
                              style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.name,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '~${currency.formatPrice(effectivePrice)} / meal',
                            style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 12),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildAttractionList(List<Attraction> attractions) {
    final currency = Provider.of<CurrencyProvider>(context, listen: false);
    return SizedBox(
      height: 205,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: attractions.length,
        itemBuilder: (context, index) {
          final a = attractions[index];
          final isFree = a.fee == 0;
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            clipBehavior: Clip.antiAlias,
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: SizedBox(
              width: 170,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      if (a.imageUrl != null && a.imageUrl!.isNotEmpty)
                        Image.network(
                          a.imageUrl!,
                          height: 100,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(height: 100, color: Colors.purple.shade50, child: const Icon(Icons.location_on)),
                        )
                      else
                        Container(height: 100, color: Colors.purple.shade50, child: const Icon(Icons.location_on)),
                      Positioned(
                        top: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            a.type,
                            style: const TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.name,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isFree ? 'FREE ENTRY' : 'Ticket: ${currency.formatPrice(a.fee)}',
                          style: TextStyle(
                            color: isFree ? Colors.green.shade700 : Colors.purple.shade700,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SizedBox(
                          width: double.infinity,
                          height: 26,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.map_outlined, size: 12),
                            label: const Text('Map', style: TextStyle(fontSize: 10)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.attractionColor,
                              side: const BorderSide(color: AppTheme.attractionColor),
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                            onPressed: () {
                              if (a.mapUrl != null && a.mapUrl!.isNotEmpty) {
                                _launchUrl(a.mapUrl!);
                              } else {
                                final q = Uri.encodeComponent('${a.name}, ${a.location ?? a.city}, Pakistan');
                                _launchUrl('https://www.google.com/maps/search/?api=1&query=$q');
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildImpossibleTripBanner(CurrencyProvider currency) {
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final outBase = _effectiveOutboundMode == 'flight' ? 22000.0 : (_effectiveOutboundMode == 'train' ? 4200.0 : 3500.0);
    final retBase = _effectiveReturnMode == 'flight' ? 22000.0 : (_effectiveReturnMode == 'train' ? 4200.0 : 3500.0);

    final goingMin = _selectedGoingTransport != null
        ? _selectedGoingTransport!.fare * groupSize
        : ((_minGoingFare ?? outBase) * groupSize);
    final returnMin = _isRoundTripTransport
        ? (_selectedReturnTransport != null
            ? _selectedReturnTransport!.fare * groupSize
            : ((_minReturnFare ?? retBase) * groupSize))
        : 0.0;
    final minTransTotal = goingMin + returnMin;

    final noHotels = _nightsCount > 0 && _hotelsLoaded && !_hasAffordableHotels && _customStayCost == null;
    final recommended = _recommendedBudget;
    final shortfall = (recommended - _budget).clamp(0.0, double.infinity);

    final outMode = _formatModeName(_effectiveOutboundMode);
    final retMode = _formatModeName(_effectiveReturnMode);

    String reason;
    if (minTransTotal > _budget && noHotels) {
      reason =
          'In your budget of ${currency.formatPrice(_budget)}, this trip isn\'t possible. Transport both ways ($outMode going + $retMode return) for $groupSize traveler${groupSize > 1 ? 's' : ''} costs ${currency.formatPrice(minTransTotal)}, and no listed hotels in ${widget.destination} fit under ${currency.formatPrice(_maxNightlyHotelBudget)}/night.';
    } else if (_effectiveTransportCost + _effectiveStayCost > _budget) {
      reason =
          'In this budget (${currency.formatPrice(_budget)}), the trip isn\'t possible with selected costs: Transport (${currency.formatPrice(_effectiveTransportCost)}) + Stay (${currency.formatPrice(_effectiveStayCost)}) exceed your total budget.';
    } else if (minTransTotal > _budget) {
      reason =
          'In your budget of ${currency.formatPrice(_budget)}, transport both ways isn\'t possible. Minimum combined fare ($outMode going + $retMode return) is ${currency.formatPrice(minTransTotal)} for $groupSize traveler${groupSize > 1 ? 's' : ''}.';
    } else {
      reason =
          'In this budget (${currency.formatPrice(_budget)}), neither suitable transport nor hotels in ${widget.destination} fit your travel allocation.';
    }

    final estimatedStayCost = _effectiveStayCost > 0
        ? _effectiveStayCost
        : (_nightsCount > 0 ? 2800.0 * _nightsCount * _roomsNeeded : 0.0);
    final estimatedDailyCost = 1800.0 * _dayCount * groupSize;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Budget Too Low for This Trip',
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    fontSize: 14.5,
                    color: const Color(0xFF991B1B),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            reason,
            style: GoogleFonts.poppins(fontSize: 12, color: const Color(0xFF7F1D1D), height: 1.4),
          ),
          const SizedBox(height: 12),
          // Suggested budget box
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFDE68A), width: 1.2),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.lightbulb_rounded, color: Color(0xFFD97706), size: 19),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Suggested Budget to Make Trip Possible',
                        style: GoogleFonts.poppins(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF92400E),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Realistic Minimum Needed',
                            style: GoogleFonts.poppins(fontSize: 10.5, color: Colors.grey[700]),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              currency.formatPrice(recommended),
                              style: GoogleFonts.poppins(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFFB45309),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (shortfall > 0) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '+${currency.formatPrice(shortfall)} more',
                              style: GoogleFonts.poppins(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFFDC2626),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: Color(0xFFFDE68A)),
                const SizedBox(height: 8),
                Text(
                  'Estimated Cost Breakdown (Both Ways):',
                  style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF92400E)),
                ),
                const SizedBox(height: 3),
                Text(
                  '• Going ($outMode, $groupSize traveler${groupSize > 1 ? 's' : ''}): ${currency.formatPrice(goingMin)}\n'
                  '${_isRoundTripTransport ? '• Return ($retMode, $groupSize traveler${groupSize > 1 ? 's' : ''}): ${currency.formatPrice(returnMin)}\n' : ''}'
                  '${_nightsCount > 0 ? '• Hotel ($_nightsCount night${_nightsCount > 1 ? 's' : ''}, $_roomsNeeded room${_roomsNeeded > 1 ? 's' : ''}): ${currency.formatPrice(estimatedStayCost)}\n' : ''}'
                  '• Meals & Local Transit ($_dayCount day${_dayCount > 1 ? 's' : ''}): ${currency.formatPrice(estimatedDailyCost)}',
                  style: GoogleFonts.poppins(fontSize: 11, color: const Color(0xFF78350F), height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  onPressed: () => _applyRecommendedBudget(recommended),
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 17),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Apply ${currency.formatPrice(recommended)}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF991B1B),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                  ),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Edit Details', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoBudgetTransportBanner(CurrencyProvider currency, {bool isReturn = false}) {
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final legCap = isReturn ? _maxReturnTransportBudget : _maxOutboundTransportBudget;
    final minPerPerson = isReturn ? _minReturnFare : _minGoingFare;
    final minTotal = minPerPerson != null ? minPerPerson * groupSize : null;
    final exceedsTotalBudget = minTotal != null && minTotal > _budget;
    final mode = isReturn ? _effectiveReturnMode : _effectiveOutboundMode;
    final modeLabel = _formatModeName(mode);
    final legLabel = isReturn
        ? 'return journey (${widget.destination} → ${widget.origin})'
        : 'going journey (${widget.origin} → ${widget.destination})';

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: exceedsTotalBudget ? const Color(0xFFFEF2F2) : const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: exceedsTotalBudget ? const Color(0xFFFCA5A5) : const Color(0xFFFDBA74),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            exceedsTotalBudget ? Icons.warning_amber_rounded : Icons.directions_bus_outlined,
            color: exceedsTotalBudget ? const Color(0xFFDC2626) : const Color(0xFFC2410C),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              minTotal == null
                  ? 'No listed $modeLabel options found for $legLabel within this budget.'
                  : exceedsTotalBudget
                      ? 'In this budget (${currency.formatPrice(_budget)}), $modeLabel for $legLabel isn\'t possible: minimum fare is ${currency.formatPrice(minTotal)} for $groupSize traveler${groupSize > 1 ? 's' : ''}.'
                      : 'No $modeLabel fits your < ${currency.formatPrice(legCap)}/person cap for $legLabel. Minimum fare is ${currency.formatPrice(minPerPerson!)}/person (${currency.formatPrice(minTotal)} total).',
              style: GoogleFonts.poppins(
                fontSize: 11.5,
                color: exceedsTotalBudget ? const Color(0xFF7F1D1D) : const Color(0xFF9A3412),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHealthScoreCard() {
    final totalBudget = _budget > 0 ? _budget : 1.0;
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final fixedTotal = _effectiveTransportCost + _effectiveStayCost;
    final remaining = _budget - fixedTotal;
    final perPersonPerDay = remaining / (_dayCount * groupSize);

    double rawScore;
    if (_isTripImpossible || remaining < 0) {
      rawScore = 0.20;
    } else {
      final spareRatio = (remaining / totalBudget).clamp(0.0, 1.0);
      final allowanceFactor = (perPersonPerDay / 3500.0).clamp(0.0, 1.0);
      rawScore = ((spareRatio * 0.5) + (allowanceFactor * 0.5)).clamp(0.25, 0.96);
    }

    final pct = (rawScore * 100).round();
    final Color statusColor;
    final String statusLabel;
    final String headline;

    if (_isTripImpossible || remaining < 0 || pct < 45) {
      statusColor = Colors.red;
      statusLabel = _isTripImpossible ? 'Not Possible' : 'Tight';
      headline = _isTripImpossible || remaining < 0
          ? 'Budget Insufficient for Trip'
          : 'Budget Feasibility: Very Tight';
    } else if (pct < 70) {
      statusColor = Colors.orange;
      statusLabel = 'Moderate';
      headline = 'Budget Feasibility: Manageable';
    } else {
      statusColor = Colors.green;
      statusLabel = 'Healthy';
      headline = 'Budget Feasibility: Excellent';
    }

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 16, offset: const Offset(0, 6)),
        ],
      ),
      child: Row(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 90,
                height: 90,
                child: CircularProgressIndicator(
                  value: rawScore,
                  strokeWidth: 9,
                  backgroundColor: Colors.grey[200],
                  valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('$pct%', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.black87)),
                  Text(statusLabel, style: TextStyle(fontSize: 10, color: statusColor, fontWeight: FontWeight.bold)),
                ],
              ),
            ],
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.black87),
                ),
                const SizedBox(height: 4),
                Text(
                  _isTripImpossible || remaining < 0
                      ? 'Current budget cannot support transport & stay. Adjust budget or customize split below.'
                      : '${widget.destination} trip for $groupSize traveler${groupSize > 1 ? 's' : ''} over $_dayCount day${_dayCount > 1 ? 's' : ''}${_nightsCount == 0 ? ' (day trip)' : ' ($_roomsNeeded room${_roomsNeeded > 1 ? 's' : ''})'}.',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCostSummary(CurrencyProvider currency) {
    final transportTotal = _effectiveTransportCost;
    final hotelTotal = _effectiveStayCost;
    final netDailyWallet = _netDailySpendable;
    final estFoodActivity = _recommendedFoodActivityCost;
    final surplus = _surplusReserve;

    final transportLabel = _customTransportCost != null
        ? '🚗 Transport (Custom)'
        : (_isRoundTripTransport ? '🚗 Transport (Both Ways)' : '🚗 Transport (One-Way)');
    final stayLabel = _customStayCost != null
        ? '🏨 Stay (Custom)'
        : (_nightsCount == 0
            ? '🏨 Day Trip (No Stay)'
            : (_selectedHotel != null
                ? '🏨 ${_selectedHotel!.name}'
                : '🏨 Stay (${_nightsCount}n × ${_roomsNeeded}r)'));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 12, offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total Trip Budget',
                      style: GoogleFonts.poppins(fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.black54),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        currency.formatPrice(_budget),
                        style: GoogleFonts.poppins(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.primaryPurple),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _showEditBudgetSplitDialog(currency),
                icon: const Icon(Icons.tune_rounded, size: 15),
                label: const Text('Edit Split', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryPurple,
                  side: const BorderSide(color: AppTheme.primaryPurple),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Smart Market-Matched Allocations
          Row(
            children: [
              _buildAllocationPill(transportLabel, currency.formatPrice(transportTotal), Colors.blue),
              const SizedBox(width: 6),
              _buildAllocationPill(stayLabel, currency.formatPrice(hotelTotal), Colors.indigo),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _buildAllocationPill('🍽️ Food & Activities', currency.formatPrice(estFoodActivity), Colors.deepOrange),
              const SizedBox(width: 6),
              _buildAllocationPill(
                surplus > 0 ? '✨ Surplus Buffer' : '🛡️ Unallocated Buffer',
                currency.formatPrice(surplus),
                const Color(0xFF059669),
              ),
            ],
          ),

          if (surplus > 5000) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.savings_outlined, size: 16, color: Color(0xFF059669)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Smart Budget Optimization: Transport & Stay are locked to realistic prices instead of rigid percentages, freeing ${currency.formatPrice(netDailyWallet)} for your daily itinerary & buffer!',
                      style: GoogleFonts.poppins(fontSize: 10.5, color: const Color(0xFF065F46)),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 8),
            Text(
              'Tip: Tap any Transport or Hotel card below to lock in its exact price, or tap "Edit Split" for own car / family stay.',
              style: GoogleFonts.poppins(fontSize: 10, color: Colors.grey[600]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOwnTransportCard(String title) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Row(
        children: [
          const Icon(Icons.directions_car_rounded, color: Color(0xFF059669), size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.poppins(fontWeight: FontWeight.bold, fontSize: 13, color: const Color(0xFF065F46)),
                ),
                const SizedBox(height: 2),
                Text(
                  'Own transport / pre-booked. Rs. 0 allocated from this budget.',
                  style: GoogleFonts.poppins(fontSize: 11, color: const Color(0xFF047857)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOwnStayCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Row(
        children: [
          const Icon(Icons.home_rounded, color: Color(0xFF059669), size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Family Stay / Own Accommodation',
                  style: GoogleFonts.poppins(fontWeight: FontWeight.bold, fontSize: 13, color: const Color(0xFF065F46)),
                ),
                const SizedBox(height: 2),
                Text(
                  'No hotel expenses required. Rs. 0 allocated from this budget.',
                  style: GoogleFonts.poppins(fontSize: 11, color: const Color(0xFF047857)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showEditBudgetSplitDialog(CurrencyProvider currency) {
    final decimals = currency.rate == 1.0 ? 0 : 2;
    final transportCtrl = TextEditingController(
      text: currency.convertFromPkr(_effectiveTransportCost).toStringAsFixed(decimals),
    );
    final stayCtrl = TextEditingController(
      text: currency.convertFromPkr(_effectiveStayCost).toStringAsFixed(decimals),
    );
    bool tempRoundTrip = _isRoundTripTransport;
    final groupSize = widget.travelers > 0 ? widget.travelers : 1;
    final minRooms = (groupSize / 5.0).ceil();
    final maxRooms = groupSize;
    int tempRooms = _roomsNeeded.clamp(minRooms, maxRooms);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final tCur = double.tryParse(transportCtrl.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
          final sCur = double.tryParse(stayCtrl.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0.0;
          final tPkr = currency.toPkr(tCur);
          final sPkr = currency.toPkr(sCur);
          final remainingPkr = _budget - tPkr - sPkr;

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Row(
              children: [
                const Icon(Icons.tune_rounded, color: AppTheme.primaryPurple, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Customize Transport & Stay', style: GoogleFonts.poppins(fontWeight: FontWeight.bold, fontSize: 15.5)),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Round-Trip Transport (Both Ways)', style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    subtitle: Text('Includes Going and Return transport legs', style: GoogleFonts.poppins(fontSize: 10.5, color: Colors.grey)),
                    value: tempRoundTrip,
                    activeColor: AppTheme.primaryPurple,
                    onChanged: (val) {
                      setDlgState(() {
                        tempRoundTrip = val;
                        final outCost = (_selectedGoingTransport != null)
                            ? _selectedGoingTransport!.fare * groupSize
                            : (_budget * 0.10);
                        final retCost = (_selectedReturnTransport != null)
                            ? _selectedReturnTransport!.fare * groupSize
                            : outCost;
                        final updatedPkr = outCost + (val ? retCost : 0.0);
                        transportCtrl.text = currency.convertFromPkr(updatedPkr).toStringAsFixed(decimals);
                      });
                    },
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: transportCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setDlgState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Transport Cost (${currency.selectedCurrency})',
                      prefixText: '${currency.symbol} ',
                      prefixIcon: const Icon(Icons.directions_bus_rounded),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      ActionChip(
                        label: const Text('Auto Market Split', style: TextStyle(fontSize: 11)),
                        onPressed: () {
                          setDlgState(() {
                            final outCeil = _getModeCeiling(_effectiveOutboundMode);
                            final retCeil = tempRoundTrip ? _getModeCeiling(_effectiveReturnMode) : 0.0;
                            final defaultT = ((outCeil + retCeil) * groupSize).clamp(0.0, _budget * 0.70);
                            transportCtrl.text = currency.convertFromPkr(defaultT).toStringAsFixed(decimals);
                          });
                        },
                      ),
                      ActionChip(
                        label: const Text('Own Car / Booked (0)', style: TextStyle(fontSize: 11)),
                        onPressed: () => setDlgState(() => transportCtrl.text = '0'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_nightsCount > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.hotel_outlined, size: 20, color: AppTheme.primaryPurple),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Rooms to Book', style: GoogleFonts.poppins(fontSize: 12, fontWeight: FontWeight.w600)),
                                Text(
                                  'Max 5 guests/room (Min $minRooms for $groupSize guest${groupSize > 1 ? 's' : ''})',
                                  style: GoogleFonts.poppins(fontSize: 9.5, color: Colors.grey[600]),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.remove_circle_outline, color: AppTheme.primaryPurple, size: 20),
                            onPressed: tempRooms > minRooms
                                ? () => setDlgState(() => tempRooms--)
                                : null,
                          ),
                          Text(
                            '$tempRooms',
                            style: GoogleFonts.poppins(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.add_circle_outline, color: AppTheme.primaryPurple, size: 20),
                            onPressed: tempRooms < maxRooms
                                ? () => setDlgState(() => tempRooms++)
                                : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: stayCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setDlgState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Hotel / Stay Cost (${currency.selectedCurrency})',
                      prefixText: '${currency.symbol} ',
                      prefixIcon: const Icon(Icons.hotel_rounded),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      ActionChip(
                        label: const Text('Auto Market Split', style: TextStyle(fontSize: 11)),
                        onPressed: () {
                          setDlgState(() {
                            final outCeil = _getModeCeiling(_effectiveOutboundMode);
                            final retCeil = tempRoundTrip ? _getModeCeiling(_effectiveReturnMode) : 0.0;
                            final defaultT = ((outCeil + retCeil) * groupSize).clamp(0.0, _budget * 0.70);
                            final defaultStay = _nightsCount > 0
                                ? ((_budget - defaultT).clamp(0.0, _budget) * 0.65)
                                : 0.0;
                            stayCtrl.text = currency.convertFromPkr(defaultStay).toStringAsFixed(decimals);
                          });
                        },
                      ),
                      ActionChip(
                        label: const Text('Family / Own Stay (0)', style: TextStyle(fontSize: 11)),
                        onPressed: () => setDlgState(() => stayCtrl.text = '0'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: remainingPkr >= 0 ? const Color(0xFFF8FAFC) : const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: remainingPkr >= 0 ? const Color(0xFFE2E8F0) : const Color(0xFFFCA5A5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Total Trip Budget:',
                                style: GoogleFonts.poppins(fontSize: 11, color: Colors.black54),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                currency.formatPrice(_budget),
                                style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Dining, Activities & Buffer:',
                                style: GoogleFonts.poppins(fontSize: 11, color: Colors.black54),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                currency.formatPrice(remainingPkr > 0 ? remainingPkr : 0),
                                style: GoogleFonts.poppins(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: remainingPkr >= 0 ? const Color(0xFF059669) : Colors.red,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  setState(() {
                    _roomsNeeded = (widget.rooms != null && widget.rooms! >= minRooms && widget.rooms! <= maxRooms)
                        ? widget.rooms!
                        : ((groupSize / 2.0).ceil()).clamp(minRooms, maxRooms);
                    _customTransportCost = null;
                    _customStayCost = null;
                    _loadAllMatchedOptions(preserveUserPicks: false);
                  });
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    const SnackBar(
                      content: Text('Reset to smart auto split based on market prices.'),
                      backgroundColor: AppTheme.primaryPurple,
                      behavior: SnackBarBehavior.floating,
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                child: const Text('Auto Reset'),
              ),
              ElevatedButton(
                onPressed: () {
                  final tRaw = transportCtrl.text.trim();
                  final sRaw = stayCtrl.text.trim();
                  if (tRaw.contains('-') || sRaw.contains('-')) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Costs cannot be negative.')),
                    );
                    return;
                  }
                  final tDisplay = double.tryParse(tRaw.replaceAll(RegExp(r'[^0-9.]'), ''));
                  final sDisplay = double.tryParse(sRaw.replaceAll(RegExp(r'[^0-9.]'), ''));
                  if (tDisplay == null || sDisplay == null || tDisplay < 0 || sDisplay < 0) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Please enter valid non-negative numbers.')),
                    );
                    return;
                  }
                  final parsedT = currency.toPkr(tDisplay);
                  final parsedS = currency.toPkr(sDisplay);
                  if (parsedT + parsedS > _budget + 1) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(content: Text('Combined Transport & Stay cannot exceed Total Trip Budget.')),
                    );
                    return;
                  }
                  setState(() {
                    _roomsNeeded = tempRooms;
                    _isRoundTripTransport = tempRoundTrip;
                    _customTransportCost = parsedT;
                    _customStayCost = parsedS;
                    _loadAllMatchedOptions(preserveUserPicks: false);
                  });
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    const SnackBar(
                      content: Text('Budget split updated! Options matched to your budget have been refreshed.'),
                      backgroundColor: Colors.green,
                      behavior: SnackBarBehavior.floating,
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryPurple,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Apply'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildAllocationPill(String title, String amount, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: color),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                amount,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
