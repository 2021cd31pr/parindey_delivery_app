import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import 'home_screen.dart';

class SignupScreen extends StatefulWidget {
  final String? initialPhone;

  const SignupScreen({super.key, this.initialPhone});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _vehicleController = TextEditingController();
  final _licenseController = TextEditingController();
  final _ageController = TextEditingController();
  final _otpController = TextEditingController();

  List<CityModel> _cities = [];
  CityModel? _selectedCity;
  bool _loadingCities = true;
  bool _submitting = false;
  bool _sendingOtp = false;
  String? _otpSentPhone;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    if (widget.initialPhone != null && widget.initialPhone!.isNotEmpty) {
      _phoneController.text = widget.initialPhone!;
    }
    _fetchCities();
  }

  void _fetchCities() async {
    setState(() => _loadingCities = true);
    final cities = await ApiService.getCities();
    if (mounted) {
      setState(() {
        _cities = cities;
        _loadingCities = false;
        _errorMessage = cities.isEmpty ? 'Could not load cities. Please retry.' : null;
        if (_cities.isNotEmpty) {
          _selectedCity = _cities.first;
        } else {
          _selectedCity = null;
        }
      });
    }
  }

  void _submitSignup() async {
    if (!_formKey.currentState!.validate()) return;
    if (_otpSentPhone != _phoneController.text.trim()) {
      setState(() => _errorMessage = 'Send a verification code to this phone number first.');
      return;
    }
    if (_selectedCity == null ||
        !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
            .hasMatch(_selectedCity!.id)) {
      setState(() => _errorMessage = 'Please select your operating city');
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    final res = await ApiService.signup(
      name: _nameController.text.trim(),
      phone: _phoneController.text.trim(),
      cityId: _selectedCity!.id,
      vehicleNumber: _vehicleController.text.trim(),
      drivingLicenseNumber: _licenseController.text.trim(),
      age: int.tryParse(_ageController.text.trim()) ?? 21,
      otp: _otpController.text.trim(),
    );

    if (!mounted) return;

    setState(() => _submitting = false);

    if (res['success'] == true) {
      final phone = _phoneController.text.trim();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('partner_phone', phone);
      await prefs.setString('partner_name', _nameController.text.trim());

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Registration successful! Welcome to Parindey Partner.'),
          backgroundColor: Color(0xFF38B000),
        ),
      );

      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (context) => HomeScreen(phone: phone)),
        (route) => false,
      );
    } else {
      setState(() {
        _errorMessage = res['message']?.toString() ?? 'Registration failed. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const primaryColor = Color(0xFF38B000);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Partner Registration'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Join Parindey Delivery Team',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                'Fill in your personal and vehicle details to get started.',
                style: TextStyle(color: Colors.grey[600]),
              ),
              const SizedBox(height: 20),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red[50],
                    border: Border.all(color: Colors.red[300]!),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_errorMessage!, style: const TextStyle(color: Colors.red)),
                ),
                const SizedBox(height: 16),
              ],

              // Card 1: Personal Info
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.person, color: primaryColor),
                          const SizedBox(width: 8),
                          const Text('Personal Information', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          labelText: 'Full Name',
                          prefixIcon: Icon(Icons.badge_outlined),
                          border: OutlineInputBorder(),
                        ),
                        validator: (val) => val == null || val.trim().isEmpty ? 'Please enter full name' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        maxLength: 10,
                        decoration: const InputDecoration(
                          labelText: 'Phone Number',
                          prefixIcon: Icon(Icons.phone),
                          border: OutlineInputBorder(),
                          counterText: '',
                        ),
                        validator: (val) => val == null || val.trim().length < 10 ? 'Enter valid 10-digit phone number' : null,
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _sendingOtp ? null : () async {
                            final phone = _phoneController.text.trim();
                            if (!RegExp(r'^\d{10}$').hasMatch(phone)) {
                              setState(() => _errorMessage = 'Enter a valid 10-digit phone number first.');
                              return;
                            }
                            setState(() { _sendingOtp = true; _errorMessage = null; });
                            final result = await ApiService.sendSignupOtp(phone);
                            if (!mounted) return;
                            setState(() {
                              _sendingOtp = false;
                              _otpSentPhone = result['success'] == true ? phone : null;
                              _errorMessage = result['success'] == true ? null : result['message']?.toString();
                            });
                            if (result['success'] == true) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(result['message']?.toString() ?? 'Verification code sent')),
                              );
                            }
                          },
                          child: Text(_sendingOtp ? 'Sending...' : 'Send verification code'),
                        ),
                      ),
                      TextFormField(
                        controller: _otpController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Verification code',
                          prefixIcon: Icon(Icons.lock_outline),
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) => value == null || value.trim().isEmpty
                            ? 'Enter the verification code' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _ageController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Age (Years)',
                          prefixIcon: Icon(Icons.cake_outlined),
                          border: OutlineInputBorder(),
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) return 'Enter your age';
                          final age = int.tryParse(val.trim());
                          if (age == null || age < 18 || age > 70) return 'Age must be between 18 and 70';
                          return null;
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Card 2: Vehicle & Operating City
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.two_wheeler, color: primaryColor),
                          const SizedBox(width: 8),
                          const Text('Vehicle & Location Details', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _loadingCities
                          ? const Center(child: CircularProgressIndicator())
                          : _cities.isEmpty
                          ? TextButton.icon(
                              onPressed: _fetchCities,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry loading cities'),
                            )
                          : DropdownButtonFormField<CityModel>(
                              initialValue: _selectedCity,
                              decoration: const InputDecoration(
                                labelText: 'Operating City',
                                prefixIcon: Icon(Icons.location_city),
                                border: OutlineInputBorder(),
                              ),
                              items: _cities
                                  .map((c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(c.state != null ? '${c.name} (${c.state})' : c.name),
                                      ))
                                  .toList(),
                              onChanged: (val) => setState(() => _selectedCity = val),
                              validator: (val) => val == null ? 'Select city' : null,
                            ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _vehicleController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Vehicle Plate Number',
                          hintText: 'e.g. MH 12 AB 1234',
                          prefixIcon: Icon(Icons.directions_bike),
                          border: OutlineInputBorder(),
                        ),
                        validator: (val) => val == null || val.trim().isEmpty ? 'Enter vehicle number' : null,
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _licenseController,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Driving License Number',
                          hintText: 'e.g. DL-1420110012345',
                          prefixIcon: Icon(Icons.card_membership),
                          border: OutlineInputBorder(),
                        ),
                        validator: (val) => val == null || val.trim().isEmpty ? 'Enter driving license number' : null,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryColor,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _submitting ? null : _submitSignup,
                child: _submitting
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Text(
                        'REGISTER AS PARTNER',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
